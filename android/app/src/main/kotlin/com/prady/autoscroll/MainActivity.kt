package com.prady.autoscroll

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import android.provider.Settings
import android.util.Log
import androidx.core.content.FileProvider
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File


class MainActivity : FlutterActivity() {

    companion object {
        private const val TAG = "MainActivity"
        private const val CHANNEL = "pdf_reader/intents"
    }

    private var channel: MethodChannel? = null
    private var lastPath: String? = null
    private var findSession: PdfFindSession? = null
    private var findSessionPath: String? = null

    // Serializes searches: concurrent text extraction for one document is both
    // wasteful and racy (two threads could each build a session).
    private val findExecutor = java.util.concurrent.Executors.newSingleThreadExecutor()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        PDFBoxResourceLoader.init(applicationContext)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialFile" -> {
                        if (lastPath == null) {
                            lastPath = extractPdfPath(intent)
                        }
                        result.success(lastPath)
                    }

                    "findMatches" -> {
                        val path = call.argument<String>("path")
                        val query = call.argument<String>("query")
                        if (path.isNullOrBlank() || query.isNullOrBlank()) {
                            result.success(emptyList<Map<String, Any>>())
                        } else {
                            findMatches(path, query, result)
                        }
                    }

                    "clearFindCache" -> {
                        findSession = null
                        findSessionPath = null
                        result.success(true)
                    }

                    "getAppVersion" -> {
                        val info = packageManager.getPackageInfo(packageName, 0)
                        result.success(info.versionName)
                    }

                    "getCacheDir" -> result.success(cacheDir.absolutePath)

                    "installApk" -> {
                        val path = call.argument<String>("path")
                        if (path.isNullOrBlank()) {
                            result.error("NO_PATH", "Missing APK path", null)
                        } else {
                            installApk(path, result)
                        }
                    }

                    "openLink" -> {
                        val url = call.argument<String>("url")
                        if (url.isNullOrBlank()) {
                            result.success(false)
                        } else {
                            try {
                                val intent = Intent(Intent.ACTION_VIEW, Uri.parse(url))
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                startActivity(intent)
                                result.success(true)
                            } catch (error: Exception) {
                                Log.e(TAG, "Could not open $url", error)
                                result.success(false)
                            }
                        }
                    }

                    else -> result.notImplemented()
                }
            }
        }
    }

    /**
     * The app is singleTop, so choosing it again while it is open delivers the
     * new document here instead of recreating the activity.
     */
    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)

        val path = extractPdfPath(intent) ?: return
        lastPath = path
        channel?.invokeMethod("openPdf", path)
    }

    private fun extractPdfPath(intent: Intent?): String? {
        if (intent == null || intent.action != Intent.ACTION_VIEW) return null
        val uri = intent.data ?: return null

        return try {
            when (uri.scheme) {
                "file" -> uri.path
                "content" -> copyToCache(uri)
                else -> null
            }
        } catch (error: Exception) {
            Log.e(TAG, "Could not read PDF from $uri", error)
            null
        }
    }

    /**
     * pdfx renders from a real file path, so content:// documents handed over
     * by other apps are copied into our cache directory first.
     */
    private fun copyToCache(uri: Uri): String? {
        val displayName = queryDisplayName(uri)
        val safeName = (displayName ?: "opened_${System.currentTimeMillis()}.pdf")
            .replace(Regex("[^A-Za-z0-9._-]"), "_")
            .let { if (it.lowercase().endsWith(".pdf")) it else "$it.pdf" }

        val imports = File(cacheDir, "imported_pdfs").apply { mkdirs() }
        val target = File(imports, safeName)

        contentResolver.openInputStream(uri)?.use { input ->
            target.outputStream().use { output -> input.copyTo(output) }
        } ?: return null

        return target.absolutePath
    }

    private fun queryDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (nameIndex >= 0 && cursor.moveToFirst()) {
                    cursor.getString(nameIndex)
                } else {
                    null
                }
            }
        } catch (error: Exception) {
            Log.w(TAG, "Could not read display name for $uri", error)
            null
        }
    }

    /**
     * Hands a downloaded APK to Android's package installer. Android 8+ makes
     * the user allow "install unknown apps" for this app first; when that is
     * missing we open the right settings page and report "permission" so the
     * UI can tell the user to come back and tap install again.
     */
    private fun installApk(path: String, result: MethodChannel.Result) {
        val apk = File(path)
        if (!apk.exists()) {
            result.error("NO_FILE", "The downloaded update is missing.", null)
            return
        }
        if (!packageManager.canRequestPackageInstalls()) {
            try {
                val settings = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                startActivity(settings)
                result.success("permission")
            } catch (error: Exception) {
                Log.e(TAG, "Could not open install permission settings", error)
                result.error("INSTALL_FAILED", error.message ?: "Settings unavailable", null)
            }
            return
        }
        try {
            val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", apk)
            val intent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, "application/vnd.android.package-archive")
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            startActivity(intent)
            result.success("started")
        } catch (error: Exception) {
            Log.e(TAG, "Could not start the installer", error)
            result.error("INSTALL_FAILED", error.message ?: "Could not start the installer", null)
        }
    }

    override fun onDestroy() {
        findExecutor.shutdownNow()
        findSession?.close()
        findSession = null
        findSessionPath = null
        super.onDestroy()
    }

    /**
     * Finds all occurrences of [query] in the PDF. Runs on a worker thread so
     * large documents never block the UI; results come back as rectangles for
     * the highlight overlay.
     */
    private fun findMatches(path: String, query: String, result: MethodChannel.Result) {
        findExecutor.execute {
            try {
                if (findSession == null || findSessionPath != path) {
                    findSession?.close()
                    findSession = PdfFindSession(path)
                    findSessionPath = path
                }
                val matches = findSession?.findAll(query) ?: emptyList()
                runOnUiThread { result.success(matches) }
            } catch (error: Exception) {
                Log.e(TAG, "Find failed in $path", error)
                findSession = null
                findSessionPath = null
                runOnUiThread {
                    result.error(
                        "FIND_FAILED",
                        error.message ?: "Could not search this PDF.",
                        null,
                    )
                }
            }
        }
    }
}
