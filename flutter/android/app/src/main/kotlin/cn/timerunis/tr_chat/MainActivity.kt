package cn.timerunis.tr_chat

import android.net.ConnectivityManager
import android.net.Network
import android.net.Uri
import android.content.Intent
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.File

class MainActivity : FlutterActivity() {
    private lateinit var incoming: IncomingFiles
    private var connection: ConnectivityManager.NetworkCallback? = null

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        incoming.receive(intent)
    }

    override fun onDestroy() {
        connection?.let {
            getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(it)
        }
        connection = null
        if (::incoming.isInitialized) incoming.close()
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        NotificationSettingsBridge(this, messenger)
        MethodChannel(messenger, "tr_chat/display").setMethodCallHandler { call, result ->
            if (call.method != "keepScreenOn") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val flag = android.view.WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
            if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
            result.success(null)
        }
        // A socket can remain open on the old network until the ping timeout.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            val manager = getSystemService(ConnectivityManager::class.java)
            val channel = MethodChannel(messenger, "tr_chat/connectivity")
            val callback = object : ConnectivityManager.NetworkCallback() {
                private var previous: Network? = manager.activeNetwork
                override fun onAvailable(network: Network) {
                    if (network == previous) return
                    previous = network
                    runOnUiThread {
                        if (connection === this) channel.invokeMethod("available", null)
                    }
                }
                override fun onLost(network: Network) {
                    if (network == previous) previous = null
                }
            }
            runCatching { manager.registerDefaultNetworkCallback(callback) }
                .onSuccess { connection = callback }
        }
        incoming = IncomingFiles(this, messenger)
        if (intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY == 0) {
            incoming.receive(intent)
        }
        MethodChannel(messenger, "tr_chat/updates").setMethodCallHandler { call, result ->
            if (call.method != "install") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                val file = File(call.arguments as String).canonicalFile
                require(file.name == "setup.apk" && file.isFile)
                require(file.parentFile?.parentFile == File(cacheDir, "tr-updates").canonicalFile)
                require(packageManager.getPackageArchiveInfo(file.path, 0)?.packageName == packageName)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                    startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                    result.success(false)
                } else {
                    val uri = FileProvider.getUriForFile(this, "$packageName.updates", file)
                    startActivity(Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, "application/vnd.android.package-archive")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    })
                    result.success(true)
                }
            } catch (_: Exception) {
                result.error("update", "Cannot open update installer", null)
            }
        }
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
