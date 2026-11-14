package com.prady.autoscroll

import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.OpenableColumns
import android.util.Log
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.text.PDFTextStripper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale

class MainActivity : FlutterActivity() {

    companion object {
        private const val TAG = "MainActivity"
        private const val CHANNEL = "pdf_reader/intents"

        private const val MAX_RESULTS = 300
        private const val MAX_MATCHES_PER_PAGE = 3
    }

    private var channel: MethodChannel? = null
    private var lastPath: String? = null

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

                    "searchPdf" -> {
                        val path = call.argument<String>("path")
                        val query = call.argument<String>("query")
                        if (path.isNullOrBlank() || query.isNullOrBlank()) {
                            result.error("INVALID_ARGS", "A file path and query are required.", null)
                        } else {
                            searchPdf(path, query, result)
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
     * Extracts the text of every page with PDFBox and returns matching page
     * numbers with a short snippet around each hit. Runs on a worker thread so
     * large documents never block the UI.
     */
    private fun searchPdf(path: String, query: String, result: MethodChannel.Result) {
        Thread {
            var document: PDDocument? = null
            try {
                document = PDDocument.load(File(path))
                val stripper = PDFTextStripper()
                val needle = query.trim().lowercase(Locale.ROOT)
                val matches = mutableListOf<Map<String, Any>>()

                for (page in 1..document.numberOfPages) {
                    stripper.startPage = page
                    stripper.endPage = page
                    val text = stripper.getText(document)
                        .replace('\u0000', ' ')
                        .trim()
                    if (text.isEmpty()) continue

                    val lower = text.lowercase(Locale.ROOT)
                    var index = lower.indexOf(needle)
                    var hits = 0
                    while (index >= 0 && hits < MAX_MATCHES_PER_PAGE) {
                        val start = (index - 70).coerceAtLeast(0)
                        val end = (index + needle.length + 90)
                            .coerceAtMost(text.length)
                        val snippet = text.substring(start, end)
                            .replace(Regex("\\s+"), " ")
                            .trim()
                        matches.add(mapOf("page" to page, "snippet" to snippet))
                        hits++
                        index = lower.indexOf(needle, index + needle.length)
                    }

                    if (matches.size >= MAX_RESULTS) break
                }

                runOnUiThread { result.success(matches) }
            } catch (error: Exception) {
                Log.e(TAG, "Search failed in $path", error)
                runOnUiThread {
                    result.error(
                        "SEARCH_FAILED",
                        error.message ?: "Could not search this PDF.",
                        null
                    )
                }
            } finally {
                try {
                    document?.close()
                } catch (error: Exception) {
                    Log.w(TAG, "Could not close document after search", error)
                }
            }
        }.start()
    }
}
