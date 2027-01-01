package app.lumora.lumora

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import kotlin.concurrent.thread

/**
 * yt-dlp on the phone, for the Online section. The Python it needs ships inside the app;
 * nothing here runs until the user turns online mode on.
 */
object OnlineEngine {
    @Volatile private var ready = false
    private val lock = Any()

    /** Unpacks Python and yt-dlp on first use (a few seconds), then does nothing. */
    private fun ensure(context: Context) {
        synchronized(lock) {
            if (!ready) {
                YoutubeDL.getInstance().init(context)
                ready = true
            }
        }
    }

    fun attach(messenger: BinaryMessenger, context: Context) {
        val app = context.applicationContext
        val main = Handler(Looper.getMainLooper())
        MethodChannel(messenger, "lumora/online").setMethodCallHandler { call, result ->
            when (call.method) {
                "kill" -> result.success(YoutubeDL.getInstance().destroyProcessById(call.argument<String>("id") ?: ""))
                // Mobile data (or a hotspot): online songs then play at the data-saving quality.
                "metered" -> result.success(
                    try {
                        (app.getSystemService(Context.CONNECTIVITY_SERVICE) as android.net.ConnectivityManager).isActiveNetworkMetered
                    } catch (_: Throwable) {
                        false
                    }
                )
                "init", "update", "run" -> thread(name = "lumora-online") {
                    try {
                        ensure(app)
                        val dl = YoutubeDL.getInstance()
                        val value: String? = when (call.method) {
                            "init" -> dl.versionName(app) ?: dl.version(app)
                            "update" -> {
                                dl.updateYoutubeDL(app, YoutubeDL.UpdateChannel.STABLE)
                                dl.versionName(app) ?: dl.version(app)
                            }
                            else -> {
                                val request = YoutubeDLRequest(emptyList())
                                request.addCommands(call.argument<List<String>>("args") ?: emptyList())
                                dl.execute(request, call.argument<String>("id"), null).out
                            }
                        }
                        main.post { result.success(value) }
                    } catch (e: Throwable) {
                        android.util.Log.e("LumoraOnline", call.method, e)
                        main.post { result.error("ONLINE", e.message ?: e.toString(), null) }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
