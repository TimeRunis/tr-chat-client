package cn.timerunis.tr_chat

import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(
            messenger, "tr_chat/documents", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue()
        ).setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "list" -> result.success(listDocuments(Uri.parse(call.arguments as String)))
                    "copy" -> {
                        val args = call.arguments as List<*>
                        val tree = Uri.parse(args[0] as String)
                        val uri = DocumentsContract.buildDocumentUriUsingTree(tree, args[1] as String)
                        val target = File(args[2] as String).canonicalFile
                        require(target.parentFile?.parentFile == cacheDir.canonicalFile)
                        require(target.parentFile!!.name.startsWith("tr-picked-"))
                        requireNotNull(contentResolver.openInputStream(uri)).use { input ->
                            target.outputStream().use { output -> input.copyTo(output) }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("document", "Cannot read selected document", null)
            }
        }
    }

    private fun listDocuments(tree: Uri): List<List<Any?>> {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(
            tree, DocumentsContract.getTreeDocumentId(tree)
        )
        val columns = arrayOf(
            Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_SIZE, Document.COLUMN_MIME_TYPE
        )
        val files = mutableListOf<List<Any?>>()
        requireNotNull(contentResolver.query(children, columns, null, null, null)).use { cursor ->
            while (cursor.moveToNext()) {
                if (cursor.getString(3) == Document.MIME_TYPE_DIR || cursor.isNull(1)) continue
                val size = if (cursor.isNull(2)) null else cursor.getLong(2)
                files.add(listOf(cursor.getString(0), cursor.getString(1), size))
            }
        }
        return files
    }
}
