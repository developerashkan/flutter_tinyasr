package dev.flutter_tinyasr

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.BufferedOutputStream
import java.io.FileOutputStream
import java.io.IOException
import java.io.OutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Decodes audio files with the codecs of the device. */
class FlutterTinyasrPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var channel: MethodChannel

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val messenger = binding.binaryMessenger
        // Decoding takes seconds: the task queue keeps it off the main thread.
        channel = MethodChannel(
            messenger, "flutter_tinyasr", StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue(),
        )
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "decode") return result.notImplemented()
        try {
            result.success(decode(call.argument<String>("input")!!, call.argument<String>("output")!!))
        } catch (e: Exception) {
            result.error("decode", "This file could not be decoded: ${e.message ?: e.javaClass.simpleName}", null)
        }
    }

    /** Writes the first audio track of [input] to [output] as 16-bit PCM. */
    private fun decode(input: String, output: String): Map<String, Int> {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(input)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: throw IOException("it has no audio track")
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            format.setInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)
            codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(format, null, null, 0)
            codec.start()
            return BufferedOutputStream(FileOutputStream(output)).use { run(extractor, codec, it) }
        } finally {
            codec?.release()
            extractor.release()
        }
    }

    private fun run(extractor: MediaExtractor, codec: MediaCodec, out: OutputStream): Map<String, Int> {
        val info = MediaCodec.BufferInfo()
        var inputEnded = false
        var sampleRate = 0
        var channels = 0
        var encoding = AudioFormat.ENCODING_PCM_16BIT
        while (true) {
            if (!inputEnded) {
                val index = codec.dequeueInputBuffer(TIMEOUT_US)
                if (index >= 0) {
                    val size = extractor.readSampleData(codec.getInputBuffer(index)!!, 0)
                    inputEnded = size < 0
                    if (inputEnded) {
                        codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                    } else {
                        codec.queueInputBuffer(index, 0, size, extractor.sampleTime, 0)
                        extractor.advance()
                    }
                }
            }
            val index = codec.dequeueOutputBuffer(info, TIMEOUT_US)
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                val format = codec.outputFormat
                val rate = format.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                val count = format.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                if (sampleRate != 0 && (rate != sampleRate || count != channels)) {
                    throw IOException("its format changes in the middle")
                }
                sampleRate = rate
                channels = count
                // Some decoders ignore the request for 16 bits.
                if (format.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                    encoding = format.getInteger(MediaFormat.KEY_PCM_ENCODING)
                }
            } else if (index >= 0) {
                if (info.size > 0) {
                    val buffer = codec.getOutputBuffer(index)!!
                    buffer.position(info.offset).limit(info.offset + info.size)
                    out.write(toPcm16(buffer.slice().order(ByteOrder.nativeOrder()), encoding))
                }
                codec.releaseOutputBuffer(index, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
            }
        }
        if (sampleRate == 0) throw IOException("it holds no sound")
        return mapOf("sampleRate" to sampleRate, "channels" to channels)
    }

    private fun toPcm16(buffer: ByteBuffer, encoding: Int): ByteArray = when (encoding) {
        AudioFormat.ENCODING_PCM_16BIT -> ByteArray(buffer.remaining()).also { buffer.get(it) }
        AudioFormat.ENCODING_PCM_FLOAT -> {
            val out = ByteBuffer.allocate(buffer.remaining() / 2).order(ByteOrder.LITTLE_ENDIAN)
            while (buffer.remaining() >= 4) {
                out.putShort((buffer.float * 32767f).coerceIn(-32768f, 32767f).toInt().toShort())
            }
            out.array()
        }
        else -> throw IOException("the decoder returned an unknown sample format ($encoding)")
    }

    private companion object {
        const val TIMEOUT_US = 10_000L
    }
}
