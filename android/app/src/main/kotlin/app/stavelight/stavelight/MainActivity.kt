package app.stavelight.stavelight

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException

class MainActivity : FlutterActivity() {
    private companion object {
        const val CHANNEL = "app.stavelight/open_file"
        const val MAX_FILE_BYTES = 64 * 1024 * 1024
        const val MAX_FILES = 20
        val SUPPORTED_EXTENSIONS = setOf("mid", "midi", "mxl", "musicxml", "xml", "zip", "pdf", "jpg", "jpeg", "png")
    }

    private class FileTooLargeException : Exception()

    private var channel: MethodChannel? = null
    private var dartReady = false
    private val pending = mutableListOf<Map<String, Any>>()

    override fun onCreate(savedInstanceState: Bundle?) {
        val initialUris = if (savedInstanceState == null) urisFromIntent(intent) else emptyList()
        super.onCreate(savedInstanceState)
        if (initialUris.isNotEmpty()) {
            pending.addAll(readFiles(initialUris))
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        channel = methodChannel
        methodChannel.setMethodCallHandler { call, result ->
            if (call.method == "ready") {
                dartReady = true
                val initial = pending.toList()
                pending.clear()
                result.success(initial)
            } else {
                result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val files = readFiles(urisFromIntent(intent))
        if (files.isEmpty()) return
        if (dartReady && channel != null) {
            channel?.invokeMethod("openFiles", files)
        } else {
            pending.addAll(files)
        }
    }

    override fun onDestroy() {
        channel?.setMethodCallHandler(null)
        channel = null
        super.onDestroy()
    }

    private fun urisFromIntent(intent: Intent?): List<Uri> {
        if (intent == null) return emptyList()
        val uris = LinkedHashSet<Uri>()
        when (intent.action) {
            Intent.ACTION_VIEW -> {
                intent.data?.let { uris.add(it) }
                addClipData(intent, uris)
            }
            Intent.ACTION_SEND -> {
                addClipData(intent, uris)
                streamExtra(intent)?.let { uris.add(it) }
            }
            Intent.ACTION_SEND_MULTIPLE -> {
                addClipData(intent, uris)
                uris.addAll(streamExtras(intent))
            }
        }
        return uris.toList()
    }

    private fun addClipData(intent: Intent, uris: MutableSet<Uri>) {
        val clip = intent.clipData ?: return
        for (i in 0 until clip.itemCount) {
            clip.getItemAt(i).uri?.let { uris.add(it) }
        }
    }

    private fun streamExtra(intent: Intent): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            val legacy: Uri? = intent.getParcelableExtra(Intent.EXTRA_STREAM)
            legacy
        }
    }

    private fun streamExtras(intent: Intent): List<Uri> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java) ?: emptyList()
        } else {
            @Suppress("DEPRECATION")
            val legacy: ArrayList<Uri>? = intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
            legacy ?: emptyList()
        }
    }

    private fun readFiles(uris: List<Uri>): List<Map<String, Any>> {
        val out = mutableListOf<Map<String, Any>>()
        for (uri in uris.take(MAX_FILES)) {
            val name = displayName(uri)
            val declaredSize = querySize(uri)
            if (declaredSize != null && declaredSize > MAX_FILE_BYTES.toLong()) {
                out.add(mapOf("name" to name, "error" to "文件超过 64 MB，无法导入。"))
                continue
            }
            try {
                val bytes = readBounded(uri)
                out.add(mapOf("name" to name, "bytes" to bytes))
            } catch (_: FileTooLargeException) {
                out.add(mapOf("name" to name, "error" to "文件超过 64 MB，无法导入。"))
            } catch (_: Exception) {
                out.add(mapOf("name" to name, "error" to "无法读取这个文件，请确认应用仍有访问权限。"))
            }
        }
        if (uris.size > MAX_FILES) {
            out.add(mapOf("name" to "其他文件", "error" to "一次最多打开 $MAX_FILES 个文件。"))
        }
        return out
    }

    private fun readBounded(uri: Uri): ByteArray {
        val input = contentResolver.openInputStream(uri) ?: throw IOException("empty stream")
        input.use { stream ->
            val out = ByteArrayOutputStream()
            val buffer = ByteArray(16 * 1024)
            while (true) {
                val read = stream.read(buffer)
                if (read < 0) break
                if (out.size() + read > MAX_FILE_BYTES) throw FileTooLargeException()
                out.write(buffer, 0, read)
            }
            return out.toByteArray()
        }
    }

    private fun querySize(uri: Uri): Long? {
        if (uri.scheme != "content") return null
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                if (!cursor.moveToFirst()) return null
                val index = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (index >= 0 && !cursor.isNull(index)) cursor.getLong(index) else null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun displayName(uri: Uri): String {
        if (uri.scheme == "content") {
            try {
                contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (index >= 0) {
                            val value = cursor.getString(index)?.trim()
                            if (!value.isNullOrEmpty()) return value
                        }
                    }
                }
            } catch (_: Exception) {
            }
        }
        val raw = uri.lastPathSegment?.substringAfterLast('/')?.trim()
        val fallback = if (raw.isNullOrEmpty()) "opened_file" else raw
        val extension = fallback.substringAfterLast('.', "").lowercase()
        return if (extension in SUPPORTED_EXTENSIONS) fallback else fallback + extensionForMime(uri)
    }

    private fun extensionForMime(uri: Uri): String {
        val mime = try {
            contentResolver.getType(uri)?.lowercase()
        } catch (_: Exception) {
            null
        } ?: return ""
        return when (mime) {
            "audio/midi", "audio/x-midi", "audio/mid", "application/x-midi", "application/midi" -> ".mid"
            "application/vnd.recordare.musicxml+xml", "application/vnd.recordare.musicxml" -> ".musicxml"
            "application/xml", "text/xml" -> ".xml"
            "application/zip", "application/x-zip-compressed" -> ".zip"
            "application/pdf" -> ".pdf"
            "image/jpeg" -> ".jpg"
            "image/png" -> ".png"
            else -> ""
        }
    }
}
