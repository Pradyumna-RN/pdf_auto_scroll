package com.prady.autoscroll

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.util.Log
import android.view.DisplayCutout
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
        private const val DISPLAY_CHANNEL = "autoscroll/display"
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

                    else -> result.notImplemented()
                }
            }
        }

        // Flutter exposes the status-bar inset but not where the camera hole
        // actually sits, so the island asks here. The rect is converted to
        // logical pixels because Flutter lays out in dp.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DISPLAY_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getCutout" -> result.success(cutoutRect())
                else -> result.notImplemented()
            }
        }
    }

    /**
     * The camera punch-hole rectangle in logical pixels, or null on devices
     * without a cutout (and on Android below 9, where the API does not exist).
     */
    private fun cutoutRect(): Map<String, Double>? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return null
        val cutout: DisplayCutout =
            window?.decorView?.rootWindowInsets?.displayCutout ?: return null
        val bounds = cutout.boundingRects.firstOrNull() ?: return null
        val density = resources.displayMetrics.density
        return mapOf(
            "left" to bounds.left / density.toDouble(),
            "top" to bounds.top / density.toDouble(),
            "right" to bounds.right / density.toDouble(),
            "bottom" to bounds.bottom / density.toDouble(),
        )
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
