package app.lumora.lumora

import android.app.UiModeManager
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Bitmap
import android.media.MediaCodec
import android.media.MediaMetadataRetriever
import android.os.Build
import android.provider.MediaStore
import android.util.Size
import java.io.ByteArrayOutputStream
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
        OnlineEngine.attach(flutterEngine.dartExecutor.binaryMessenger, this)
        // A TV (Android TV, Google TV, Fire TV) is driven by a remote: the app lays out
        // its keys for that.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lumora/device").setMethodCallHandler { call, result ->
            if (call.method != "isTv") { result.notImplemented(); return@setMethodCallHandler }
            val ui = getSystemService(Context.UI_MODE_SERVICE) as? UiModeManager
            val tv = ui?.currentModeType == Configuration.UI_MODE_TYPE_TELEVISION ||
                packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
                packageManager.hasSystemFeature("amazon.hardware.fire_tv")
            result.success(tv)
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lumora/decode").setMethodCallHandler { call, result ->
            if (call.method == "songs") {
                thread(name = "lumora-songs") {
                    val minMs = (call.argument<Int>("minMs") ?: 30_000).toLong()
                    val r = try { songs(minMs) } catch (e: Throwable) { null }
                    main.post { result.success(r) }
                }
                return@setMethodCallHandler
            }
            val input = call.argument<String>("in")
            if (call.method == "meta" && input != null) {
                val wantArt = call.argument<Boolean>("art") ?: true
                thread(name = "lumora-meta", priority = Thread.MIN_PRIORITY) {
                    val r = try { meta(input, wantArt) } catch (e: Throwable) { null }
                    main.post { result.success(r) }
                }
                return@setMethodCallHandler
            }
            val output = call.argument<String>("out")
            if (call.method != "decode" || input == null || output == null) {
                result.notImplemented()
                return@setMethodCallHandler
            }
            thread(name = "lumora-decode", priority = Thread.MIN_PRIORITY) {
                val seconds = call.argument<Int>("seconds") ?: 0
                val ok = try { decode(input, output, seconds) } catch (e: Throwable) { false }
                if (!ok) { File("$output.part").delete(); File(output).delete() }
                main.post { result.success(ok) }
            }
        }
    }

    /**
     * Every song Android has indexed, on the phone and on any SD card ("songs"). Android
     * marks ringtones, alarms and notification sounds as not music; clips shorter than
     * [minMs] are left out too, and listed apart ("short") so a folder walk skips them as well.
     */
    private fun songs(minMs: Long): Map<String, List<String>> {
        val volumes = if (Build.VERSION.SDK_INT >= 29) {
            MediaStore.getExternalVolumeNames(this).map { MediaStore.Audio.Media.getContentUri(it) }
        } else {
            listOf(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI)
        }
        @Suppress("DEPRECATION") // still the file's path, and the only way to read it by path
        val cols = arrayOf(MediaStore.Audio.Media.DATA, MediaStore.Audio.Media.DURATION)
        val out = LinkedHashSet<String>()
        val short = ArrayList<String>()
        for (uri in volumes) {
            contentResolver.query(uri, cols, "${MediaStore.Audio.Media.IS_MUSIC} != 0", null, null)?.use { c ->
                val path = c.getColumnIndexOrThrow(cols[0])
                val length = c.getColumnIndexOrThrow(cols[1])
                while (c.moveToNext()) {
                    val file = c.getString(path) ?: continue
                    val ms = c.getLong(length)
                    if (ms in 1 until minMs) { short.add(file); continue } // 0 means not known yet: keep it
                    out.add(file)
                }
            }
        }
        return mapOf("songs" to out.toList(), "short" to short)
    }

    /**
     * Tags and cover for a song Lumora's own reader couldn't handle, from the phone itself.
     * The cover comes from the file, or else from MediaStore, which also checks the folder
     * for cover.jpg / AlbumArt.jpg (files a music app isn't allowed to open on its own).
     */
    private fun meta(path: String, wantArt: Boolean): Map<String, Any?> {
        val out = HashMap<String, Any?>()
        val mmr = MediaMetadataRetriever()
        try {
            mmr.setDataSource(path)
            out["title"] = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE)
            out["artist"] = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ARTIST)
            out["album"] = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUM)
            out["albumArtist"] = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST)
            out["genre"] = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_GENRE)
            out["durationMs"] = mmr.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
            if (wantArt) mmr.embeddedPicture?.let { if (it.size in 64..(30 shl 20)) out["art"] = it }
        } catch (e: Exception) {
        } finally {
            try { mmr.release() } catch (e: Exception) {}
        }
        if (wantArt && out["art"] == null && Build.VERSION.SDK_INT >= 29) {
            try {
                val base = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
                @Suppress("DEPRECATION")
                val id = contentResolver.query(base, arrayOf(MediaStore.Audio.Media._ID), "${MediaStore.Audio.Media.DATA}=?", arrayOf(path), null)
                    ?.use { c -> if (c.moveToFirst()) c.getLong(0) else null }
                if (id != null) {
                    val bmp = contentResolver.loadThumbnail(ContentUris.withAppendedId(base, id), Size(800, 800), null)
                    val buf = ByteArrayOutputStream()
                    bmp.compress(Bitmap.CompressFormat.JPEG, 90, buf)
                    bmp.recycle()
                    out["art"] = buf.toByteArray()
                }
            } catch (e: Exception) {
                // no cover anywhere: Lumora shows its placeholder
            }
        }
        return out
    }

    /**
     * Decodes [input] with the phone's own codecs into a small file for Lumora's beat map:
     * int32 rate, int32 channels (1), then mono int16 samples near 8 kHz. Little-endian.
     */
    /** The song as ~8 kHz mono PCM; only its first [seconds] when that is above 0. */
    private fun decode(input: String, output: String, seconds: Int = 0): Boolean {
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
        var rate = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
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
        var step = maxOf(1, rate / 8000)
        // Same cap as Dart's maxAnalysedMinutes, and a wall-clock limit for stuck decoders.
        fun cap() = (rate / step).toLong() * (if (seconds > 0) minOf(seconds, 60 * 30) else 60 * 30)
        var maxOut = cap()
        var written = 0L
        val deadline = System.currentTimeMillis() + 120_000
        val tmp = File("$output.part")
        val out = BufferedOutputStream(FileOutputStream(tmp), 1 shl 16)
        out.write(ByteArray(8)) // the header, filled in at the end once the real rate is known
        val info = MediaCodec.BufferInfo()
        val word = ByteBuffer.allocate(2).order(ByteOrder.LITTLE_ENDIAN)
        var acc = 0L
        var n = 0
        var inputDone = false
        var pcm = ShortArray(0)
        try {
            while (written < maxOut) {
                if (System.currentTimeMillis() > deadline) return false
                // Hand the decoder every input slot that is free, without waiting, then take
                // output with a short wait. Waiting 10 ms on each side made a song take seconds.
                while (!inputDone) {
                    val i = codec.dequeueInputBuffer(0)
                    if (i < 0) break
                    val size = ex.readSampleData(codec.getInputBuffer(i)!!, 0)
                    if (size < 0) {
                        codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                        inputDone = true
                    } else {
                        codec.queueInputBuffer(i, 0, size, ex.sampleTime, 0)
                        ex.advance()
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 2_000)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    val f = codec.outputFormat
                    ch = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                    val enc = if (f.containsKey(MediaFormat.KEY_PCM_ENCODING)) f.getInteger(MediaFormat.KEY_PCM_ENCODING) else 2
                    val outRate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                    if (ch < 1 || enc != 2) return false
                    if (outRate != rate) {
                        // HE-AAC files report half the rate they decode at. Fine before any
                        // sample is written; a change midway would garble the timing.
                        if (written > 0 || n > 0 || outRate < 2000) return false
                        rate = outRate
                        step = maxOf(1, rate / 8000)
                        maxOut = cap()
                    }
                } else if (o >= 0) {
                    val buf = codec.getOutputBuffer(o)!!.order(ByteOrder.LITTLE_ENDIAN)
                    buf.position(info.offset)
                    // One bulk copy, then plain array reads: far quicker than a read per sample.
                    val count = info.size / 2
                    if (pcm.size < count) pcm = ShortArray(count)
                    buf.asShortBuffer().get(pcm, 0, count)
                    val frames = count / ch
                    for (k in 0 until frames) {
                        var m = 0
                        for (c in 0 until ch) m += pcm[k * ch + c]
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
        if (written == 0L) return false
        java.io.RandomAccessFile(tmp, "rw").use {
            it.write(ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putInt(rate / step).putInt(1).array())
        }
        return tmp.renameTo(File(output))
    }
}
