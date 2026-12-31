package org.openhkamp.openmeister40

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.concurrent.Executors

/** Receive one document per intent. Only Dart understands the archive format. */
class MainActivity : FlutterActivity() {
    private val reader = Executors.newSingleThreadExecutor()
    private val pending = ArrayDeque<Uri>()
    private lateinit var channel: MethodChannel
    private var ready = false
    private var reading = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "org.openhkamp.openmeister40/documents")
        channel.setMethodCallHandler { call, result ->
            if (call.method == "ready") {
                ready = true
                result.success(null)
                drain()
            } else {
                result.notImplemented()
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState == null &&
            intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0
        ) receive(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receive(intent)
    }

    @Suppress("DEPRECATION") // Also support pre-API 33 devices.
    private fun receive(intent: Intent) {
        val uri = try {
            when (intent.action) {
                Intent.ACTION_VIEW -> intent.data
                Intent.ACTION_SEND -> intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
                    ?: intent.clipData?.takeIf { it.itemCount == 1 }?.getItemAt(0)?.uri
                else -> return
            }
        } catch (_: RuntimeException) {
            null // Malformed extras are untrusted.
        }
        if (uri?.scheme != ContentResolver.SCHEME_CONTENT || uri.authority.isNullOrEmpty()) return
        if (pending.size >= 8) {
            if (ready) channel.invokeMethod("error", "Too many incoming memories. Try again.")
            return
        }
        pending.addLast(uri)
        drain()
    }

    // Defer cold-start intents until the catalog has opened. Providers can
    // stream from cloud storage, so perform bounded reads off the UI thread.
    private fun drain() {
        if (!ready || reading || pending.isEmpty()) return
        val uri = pending.removeFirst()
        reading = true
        reader.execute {
            val bytes = try {
                readDocument(uri)
            } catch (_: Exception) {
                null
            }
            runOnUiThread {
                if (isDestroyed || !ready) return@runOnUiThread
                if (bytes == null) {
                    channel.invokeMethod("error", "Cannot read document. Maximum size is 4 MiB.")
                } else {
                    channel.invokeMethod("open", bytes)
                }
                reading = false
                drain()
            }
        }
    }

    private fun readDocument(uri: Uri): ByteArray {
        val output = ByteArrayOutputStream()
        val input = contentResolver.openInputStream(uri) ?: throw IOException()
        input.use {
            val chunk = ByteArray(8192)
            while (true) {
                val count = it.read(chunk)
                if (count < 0) break
                if (output.size() + count > 4 * 1024 * 1024) throw IOException()
                output.write(chunk, 0, count)
            }
        }
        return output.toByteArray()
    }

    override fun onDestroy() {
        ready = false
        if (::channel.isInitialized) channel.setMethodCallHandler(null)
        reader.shutdownNow()
        super.onDestroy()
    }
}
