package cn.timerunis.tr_chat

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.IntentCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

// Copy while the sending app's temporary grant is valid, without blocking the UI.
class IncomingFiles(context: Context, messenger: BinaryMessenger) {
    private val app = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val channel = MethodChannel(messenger, "tr_chat/incoming")
    private val pending = mutableListOf<List<String>>()
    private var ready = false
    private var closed = false

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method == "ready") {
                ready = true
                result.success(pending.toList())
                pending.clear()
            } else {
                result.notImplemented()
            }
        }
    }

    fun receive(intent: Intent) {
        if (intent.action !in setOf(Intent.ACTION_VIEW, Intent.ACTION_SEND,
                                    Intent.ACTION_SEND_MULTIPLE)) return
        val uris = runCatching {
            val items = linkedSetOf<Uri>()
            when (intent.action) {
                Intent.ACTION_VIEW -> intent.data?.let { items.add(it) }
                Intent.ACTION_SEND -> IntentCompat.getParcelableExtra(
                    intent, Intent.EXTRA_STREAM, Uri::class.java
                )?.let { items.add(it) }
                else -> IntentCompat.getParcelableArrayListExtra(
                    intent, Intent.EXTRA_STREAM, Uri::class.java
                )?.let { items.addAll(it) }
            }
            intent.clipData?.let { clip ->
                for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let { items.add(it) }
            }
            items.toList()
        }.getOrDefault(emptyList())
        worker.execute {
            val paths = mutableListOf<String>()
            try {
                for (uri in uris) paths.add(copy(uri))
            } catch (_: Exception) {
                discard(paths)
                paths.clear()
            }
            main.post {
                when {
                    closed -> discard(paths)
                    ready -> channel.invokeMethod("files", paths)
                    else -> pending.add(paths)
                }
            }
        }
    }

    private fun copy(uri: Uri): String {
        require(uri.scheme == "content" && uri.authority != "${app.packageName}.updates")
        val resolver = app.contentResolver
        val column = OpenableColumns.DISPLAY_NAME
        val display = runCatching {
            resolver.query(uri, arrayOf(column), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(it.getColumnIndexOrThrow(column)) else null
            }
        }.getOrNull()
        var name = display?.substringAfterLast('/')?.replace('\\', '_')
            ?.trim()?.trimEnd('.')?.ifBlank { null } ?: "file"
        if (!name.contains('.')) {
            val ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(resolver.getType(uri))
            if (ext != null) name += ".$ext"
        }
        val dir = File(app.cacheDir, "tr-picked-${UUID.randomUUID()}")
        check(dir.mkdir())
        val target = File(dir, name)
        try {
            require(target.canonicalFile.parentFile == dir.canonicalFile)
            requireNotNull(resolver.openInputStream(uri)).use { input ->
                target.outputStream().use { output -> input.copyTo(output) }
            }
            return target.path
        } catch (e: Exception) {
            target.delete()
            dir.delete()
            throw e
        }
    }

    private fun discard(paths: List<String>) {
        for (path in paths) {
            val file = File(path)
            file.delete()
            file.parentFile?.delete()
        }
    }

    fun close() {
        closed = true
        channel.setMethodCallHandler(null)
        worker.shutdown()
        pending.forEach(::discard)
    }
}
