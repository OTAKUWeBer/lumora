package app.lumora.lumora

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Handler
import android.os.Looper
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.concurrent.thread

// AudioServiceActivity keeps the Flutter engine alive for background playback.
class MainActivity : AudioServiceActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val main = Handler(Looper.getMainLooper())
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lumora/decode").setMethodCallHandler { call, result ->
            val input = call.argument<String>("in")
            val output = call.argument<String>("out")
            if (call.method != "decode" || input == null || output == null) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            thread(name = "lumora-decode", priority = Thread.MIN_PRIORITY) {
                val ok = try { decode(input, output) } catch (e: Throwable) { false }
                if (!ok) { File("$output.part").delete(); File(output).delete() }
                main.post { result.success(ok) }
            }
        }
    }

    /**
     * Decodes [input] with the phone's own codecs into a small file for Lumora's beat map:
     * int32 rate, int32 channels (1), then mono int16 samples near 8 kHz. Little-endian.
     */
    private fun decode(input: String, output: String): Boolean {
        val ex = MediaExtractor()
        try {
            ex.setDataSource(input)
        } catch (e: Exception) {
            ex.release()
            return false
        }
        val track = (0 until ex.trackCount).firstOrNull {
            ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
        } ?: return false.also { ex.release() }
        ex.selectTrack(track)
        val fmt = ex.getTrackFormat(track)
        val rate = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var ch = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        if (rate < 2000 || ch < 1) return false.also { ex.release() }
        val codec = try {
            MediaCodec.createDecoderByType(fmt.getString(MediaFormat.KEY_MIME)!!).also {
                it.configure(fmt, null, null, 0)
                it.start()
            }
        } catch (e: Exception) {
            ex.release()
            return false
        }
        val step = maxOf(1, rate / 8000)
        // Same cap as Dart's maxAnalysedMinutes, and a wall-clock limit for stuck decoders.
        val maxOut = (rate / step).toLong() * 60 * 30
        var written = 0L
        val deadline = System.currentTimeMillis() + 120_000
        val tmp = File("$output.part")
        val out = BufferedOutputStream(FileOutputStream(tmp), 1 shl 16)
        val header = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putInt(rate / step).putInt(1)
        out.write(header.array())
        val info = MediaCodec.BufferInfo()
        val word = ByteBuffer.allocate(2).order(ByteOrder.LITTLE_ENDIAN)
        var acc = 0L
        var n = 0
        var inputDone = false
        try {
            while (written < maxOut) {
                if (System.currentTimeMillis() > deadline) return false
                if (!inputDone) {
                    val i = codec.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val size = ex.readSampleData(codec.getInputBuffer(i)!!, 0)
                        if (size < 0) {
                            codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(i, 0, size, ex.sampleTime, 0)
                            ex.advance()
                        }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 10_000)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val f = codec.outputFormat
                    ch = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    val enc = if (f.containsKey(MediaFormat.KEY_PCM_ENCODING)) f.getInteger(MediaFormat.KEY_PCM_ENCODING) else 2
                    // Only 16-bit PCM at the rate we wrote in the header.
                    if (ch < 1 || enc != 2 || f.getInteger(MediaFormat.KEY_SAMPLE_RATE) != rate) return false
                } else if (o >= 0) {
                    val buf = codec.getOutputBuffer(o)!!.order(ByteOrder.LITTLE_ENDIAN)
                    buf.position(info.offset)
                    val shorts = buf.asShortBuffer()
                    val frames = info.size / 2 / ch
                    for (k in 0 until frames) {
                        var m = 0
                        for (c in 0 until ch) m += shorts.get(k * ch + c)
                        acc += m / ch
                        if (++n == step) {
                            word.clear()
                            word.putShort((acc / step).toInt().toShort())
                            out.write(word.array())
                            written++
                            acc = 0
                            n = 0
                        }
                    }
                    codec.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
        } finally {
            try { codec.stop() } catch (_: Exception) {}
            codec.release()
            ex.release()
            out.close()
        }
        return written > 0 && tmp.renameTo(File(output))
    }
}
