package com.prady.autoscroll

import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.PDPage
import com.tom_roush.pdfbox.text.PDFTextStripper
import com.tom_roush.pdfbox.text.TextPosition
import java.io.File

import android.util.Log
import java.util.ArrayList

/**
 * Walks a PDF's text glyphs once and produces page-local match rectangles
 * (normalized 0..1 over the page crop box) for a query, in document order.
 *
 * Rects are used to draw highlight boxes over the rasterized pages, so the
 * caller doesn't need to know page dimensions.
 */
class PdfFindSession(path: String) {
    private data class PageData(
        val index: Int, // 0-based page number
        val width: Float,
        val height: Float,
        val rotation: Int,
        val text: String,
        // For every char in `text`, either a TextPosition or null (synthetic space).
        val charPositions: List<TextPosition?>,
        // Char indices in `text` that are hard line breaks (not word spaces).
        val lineBreaks: Set<Int>,
        // Whitespace-collapsed, lowercased text used for matching.
        val searchText: String,
        // Maps every `searchText` char back to a char index in `text`.
        val searchIndex: IntArray,
    )

    private val pages: List<PageData> = try {
        loadPages(path)
    } catch (e: Exception) {
        Log.w("PdfFind", "Could not load text for $path: ${e.message}")
        emptyList()
    }

    val isAvailable: Boolean get() = pages.isNotEmpty()

    fun close() = Unit // PDDocument is closed after loadPages

    private fun loadPages(path: String): List<PageData> {
        val document = PDDocument.load(File(path))
        val result = ArrayList<PageData>(document.numberOfPages)
        try {
            val stripper = PositionCollector()
            for (pageIndex in 0 until document.numberOfPages) {
                val page = document.getPage(pageIndex) as PDPage
                stripper.reset()
                stripper.startPage = pageIndex + 1
                stripper.endPage = pageIndex + 1
                stripper.getText(document)

                val cropBox = page.cropBox
                result.add(buildPageData(pageIndex, cropBox.width, cropBox.height, page.rotation, stripper.positions))
            }
        } finally {
            try {
                document.close()
            } catch (_: Exception) {
            }
        }
        return result
    }

    /**
     * A stripper that remembers raw glyph positions (read order) instead of
     * emitting text. Grouping into lines is done in [buildPageData], which
     * works for both horizontally written English and rotated pages.
     */
    private class PositionCollector : PDFTextStripper() {
        val positions = ArrayList<TextPosition>()

        init {
            sortByPosition = true
        }

        fun reset() {
            positions.clear()
        }

        override fun processTextPosition(tp: TextPosition) {
            positions.add(tp)
        }
    }

    /**
     * Groups glyph coordinates into visual lines, builds the page's text,
     * and keeps a char→glyph map so a match range can be turned into a rect.
     */
    private fun buildPageData(
        index: Int,
        width: Float,
        height: Float,
        rotation: Int,
        rawGlyphs: List<TextPosition>,
    ): PageData {
        if (rawGlyphs.isEmpty() || width <= 0f || height <= 0f) {
            return PageData(
                index,
                width.coerceAtLeast(1f),
                height.coerceAtLeast(1f),
                rotation,
                "",
                emptyList(),
                emptySet(),
                "",
                IntArray(0),
            )
        }

        // Group into lines by Y proximity (sorted by Y descending = reading order top→bottom).
        val byY = rawGlyphs.sortedByDescending { it.yDirAdj }
        val lines = mutableListOf<MutableList<TextPosition>>()
        var current: MutableList<TextPosition>? = null
        var currentY = 0f
        for (glyph in byY) {
            val y = glyph.yDirAdj
            val tolerance = (glyph.height * 0.6f).coerceAtLeast(2f)
            if (current == null || kotlin.math.abs(y - currentY) > tolerance) {
                current = mutableListOf()
                lines.add(current)
                currentY = y
            }
            current.add(glyph)
        }
        // Sort each line left-to-right.
        for (line in lines) {
            line.sortBy { it.xDirAdj }
        }

        val text = StringBuilder()
        val charPositions = ArrayList<TextPosition?>()
        val lineBreaks = HashSet<Int>()

        lines.forEachIndexed { lineIdx, line ->
            // Lines are already sorted top→bottom; emit them in that order.
            var previousEnd = Float.NEGATIVE_INFINITY
            for (glyph in line) {
                // Insert a synthetic space when there's a horizontal gap between glyphs.
                val gap = glyph.xDirAdj - previousEnd
                if (previousEnd != Float.NEGATIVE_INFINITY && gap > glyph.height * 0.5f) {
                    text.append(' ')
                    charPositions.add(null)
                }
                text.append(glyph.unicode ?: " ")
                charPositions.add(glyph)
                previousEnd = glyph.xDirAdj + glyph.widthDirAdj
            }
            if (lineIdx != lines.size - 1) {
                text.append('\n')
                lineBreaks.add(text.length - 1)
                charPositions.add(null)
            }
        }

        val search = buildSearchIndex(text)
        return PageData(
            index,
            width,
            height,
            rotation,
            text.toString(),
            charPositions,
            lineBreaks,
            search.first,
            search.second,
        )
    }

    /**
     * Produces the text actually matched against. Comparing raw extracted text
     * makes ordinary queries fail whenever the phrase wraps onto the next line
     * (PDFs put a newline there) or a word is hyphenated at the margin. Here
     * whitespace runs collapse to a single space, line-break hyphens are
     * dropped, and everything is lowercased. [IntArray] keeps the mapping back
     * to the original char indices so a match can still be turned into rects.
     */
    private fun buildSearchIndex(raw: StringBuilder): Pair<String, IntArray> {
        val sb = StringBuilder(raw.length)
        val map = ArrayList<Int>(raw.length)
        var pendingSpace = false
        var i = 0
        while (i < raw.length) {
            val ch = raw[i]
            when {
                ch == '\r' -> i++
                ch.isWhitespace() -> {
                    if (sb.isNotEmpty()) pendingSpace = true
                    i++
                }
                ch == '\u00AD' -> {
                    // Soft hyphen: not part of the word.
                    pendingSpace = false
                    i++
                }
                isHyphenAtBreak(raw, i) -> {
                    // "hyphen-\nated" searches as "hyphenated".
                    pendingSpace = false
                    i++
                    while (i < raw.length && raw[i].isWhitespace()) i++
                }
                else -> {
                    if (pendingSpace) {
                        sb.append(' ')
                        map.add(i)
                        pendingSpace = false
                    }
                    sb.append(ch.lowercaseChar())
                    map.add(i)
                    i++
                }
            }
        }
        return sb.toString() to map.toIntArray()
    }

    private fun isHyphenAtBreak(text: CharSequence, index: Int): Boolean {
        if (text[index] != '-' && text[index] != '\u2010') return false
        val next = index + 1
        if (next >= text.length) return false
        val c = text[next]
        return c == '\n' || c == '\r' || c.isWhitespace()
    }

    /** Normalizes a query the same way page text is normalized for matching. */
    private fun normalizeQuery(query: String): String {
        val sb = StringBuilder(query.length)
        var pendingSpace = false
        for (ch in query) {
            when {
                ch.isWhitespace() -> if (sb.isNotEmpty()) pendingSpace = true
                ch == '\u00AD' -> Unit
                else -> {
                    if (pendingSpace) {
                        sb.append(' ')
                        pendingSpace = false
                    }
                    sb.append(ch.lowercaseChar())
                }
            }
        }
        return sb.toString()
    }

    data class Match(
        val page: Int,
        val x: Float,
        val y: Float,
        val w: Float,
        val h: Float,
        val rotation: Int,
    )

    fun findAll(query: String): List<Map<String, Any>> {
        val needle = normalizeQuery(query).trim()
        if (needle.isEmpty() || pages.isEmpty()) return emptyList()

        val matches = ArrayList<Map<String, Any>>()
        var matchId = 0
        for (page in pages) {
            if (page.searchText.isEmpty()) continue
            val haystack = page.searchText
            var searchFrom = 0
            while (true) {
                val start = haystack.indexOf(needle, searchFrom)
                if (start < 0) break
                val end = start + needle.length

                // A whole phrase that wrapped across lines is one match split
                // into several rectangles, all sharing the same match id.
                val originalStart = page.searchIndex[start]
                val originalEnd = page.searchIndex[end - 1] + 1
                val rects = rectForRange(page, originalStart until originalEnd)
                for (rect in rects) {
                    matches.add(
                        mapOf(
                            "page" to page.index + 1,
                            "match" to matchId,
                            "x" to rect[0],
                            "y" to rect[1],
                            "w" to rect[2],
                            "h" to rect[3],
                            "rotation" to page.rotation,
                        ),
                    )
                }
                matchId++
                searchFrom = end
                if (matchId >= 500) return matches
            }
        }
        return matches
    }

    /**
     * Turns a char range in the extracted text into one rect per visual line
     * touched. Coordinates are normalized 0..1 (y from the crop box's top,
     * matching Flutter's coordinate space).
     */
    private fun rectForRange(page: PageData, range: IntRange): List<FloatArray> {
        val w = page.width
        val h = page.height
        if (w <= 0f || h <= 0f) return emptyList()

        data class Accumulator(
            var minX: Float,
            var maxX: Float,
            var minYBottom: Float,
            var maxTopFromBottom: Float,
        )

        var currentLineY: Float? = null
        var current = Accumulator(Float.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY, Float.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY)
        var touched = false
        val out = mutableListOf<FloatArray>()

        fun flush() {
            if (touched) {
                val left = (current.minX / w).coerceIn(0f, 1f)
                val top = ((h - current.maxTopFromBottom) / h).coerceIn(0f, 1f)
                val right = (current.maxX / w).coerceIn(0f, 1f)
                val bottom = ((h - current.minYBottom) / h).coerceIn(0f, 1f)
                out.add(
                    floatArrayOf(
                        left,
                        top,
                        (right - left).coerceAtLeast(0.001f),
                        (bottom - top).coerceAtLeast(0.001f),
                    ),
                )
            }
            current = Accumulator(Float.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY, Float.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY)
            currentLineY = null
            touched = false
        }

        for (index in range) {
            val glyph = page.charPositions.getOrNull(index)
            if (glyph == null) {
                // A hard line break starts a new rectangle; a synthetic word
                // space stays inside the current one.
                if (index in page.lineBreaks) flush()
                continue
            }
            val lineY = glyph.yDirAdj
            if (currentLineY == null || kotlin.math.abs(lineY - currentLineY!!) > (glyph.height * 0.6f).coerceAtLeast(2f)) {
                flush()
                currentLineY = lineY
            }
            val x0 = glyph.xDirAdj
            val x1 = x0 + glyph.widthDirAdj
            val yBottom = glyph.yDirAdj
            val yTop = glyph.yDirAdj + glyph.height
            if (x0 < current.minX) current.minX = x0
            if (x1 > current.maxX) current.maxX = x1
            if (yBottom < current.minYBottom) current.minYBottom = yBottom
            if (yTop > current.maxTopFromBottom) current.maxTopFromBottom = yTop
            touched = true
        }
        flush()
        return out
    }
}
