package com.gohil78.vayro

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.util.concurrent.Executors

// FragmentActivity: local_auth (fingerprint unlock for hidden chats) needs it.
//
// "vayro/content": read a picked content:// file in blocks straight from the
// document provider (positional reads, off the UI thread), so a 1.5 GB file
// is never copied into the cache before it can be sent phone-to-phone.
class MainActivity : FlutterFragmentActivity() {
    private val io = Executors.newSingleThreadExecutor()
    private val open = HashMap<String, Pair<ParcelFileDescriptor, FileChannel>>()

    private fun channelOf(uri: String): FileChannel {
        open[uri]?.let { return it.second }
        val pfd = contentResolver.openFileDescriptor(Uri.parse(uri), "r") ?: throw IllegalStateException("cannot open $uri")
        val ch = FileInputStream(pfd.fileDescriptor).channel
        open[uri] = Pair(pfd, ch)
        return ch
    }

    private fun closeOne(uri: String) {
        open.remove(uri)?.let { try { it.second.close() } catch (_: Exception) {}; try { it.first.close() } catch (_: Exception) {} }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vayro/keepalive").setMethodCallHandler { call, result ->
            try {
                val i = Intent(this, TransferService::class.java)
                if (call.argument<Boolean>("on") == true) {
                    i.putExtra("text", call.argument<String>("text"))
                    if (Build.VERSION.SDK_INT >= 26) startForegroundService(i) else startService(i)
                } else {
                    stopService(i)
                }
                result.success(null)
            } catch (e: Exception) {
                result.success(null) // not allowed right now (e.g. from the background): the transfer still runs while the app is open
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vayro/content").setMethodCallHandler { call, result ->
            val uri = call.argument<String>("uri")
            if (uri == null) { result.error("arg", "uri missing", null); return@setMethodCallHandler }
            io.execute {
                try {
                    val out: Any? = when (call.method) {
                        "stat" -> {
                            var size = -1L
                            var name: String? = null
                            contentResolver.query(Uri.parse(uri), arrayOf(OpenableColumns.SIZE, OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                                if (c.moveToFirst()) {
                                    val si = c.getColumnIndex(OpenableColumns.SIZE)
                                    val ni = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                                    if (si >= 0 && !c.isNull(si)) size = c.getLong(si)
                                    if (ni >= 0) name = c.getString(ni)
                                }
                            }
                            if (size < 0) size = try { channelOf(uri).size() } catch (_: Exception) { -1L }
                            mapOf("size" to size, "name" to name)
                        }
                        "read" -> {
                            val offset = (call.argument<Number>("offset") ?: 0).toLong()
                            val length = (call.argument<Number>("length") ?: 0).toInt()
                            val ch = channelOf(uri)
                            val buf = ByteBuffer.allocate(length)
                            var pos = offset
                            while (buf.hasRemaining()) {
                                val n = ch.read(buf, pos)
                                if (n <= 0) break
                                pos += n
                            }
                            val arr = ByteArray(buf.position())
                            buf.flip(); buf.get(arr)
                            arr
                        }
                        "close" -> { closeOne(uri); null }
                        else -> throw UnsupportedOperationException(call.method)
                    }
                    runOnUiThread { result.success(out) }
                } catch (e: Exception) {
                    closeOne(uri)
                    runOnUiThread { result.error("io", e.toString(), null) }
                }
            }
        }
    }

    override fun onDestroy() {
        for (u in open.keys.toList()) closeOne(u)
        super.onDestroy()
    }
}
