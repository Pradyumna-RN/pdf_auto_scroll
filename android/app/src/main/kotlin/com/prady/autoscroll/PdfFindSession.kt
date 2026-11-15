package com.prady.autoscroll

import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.PDPage
import com.tom_roush.pdfbox.text.PDFTextStripper
import com.tom_roush.pdfbox.text.TextPosition
import java.io.File

import android.util.Log
import java.util.ArrayList
import java.util.TreeMap
import java.util.TreeSet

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
                val rotation = page.rotation
                // PdfRenderer (pdfx) rotates the page when rendering, so the
                // coordinate space we normalize against must be the displayed
                // one (width/height swap for 90/270).
                val displayWidth = if (rotation == 90 || rotation == 270) cropBox.height else cropBox.width
                val displayHeight = if (rotation == 90 || rotation == 270) cropBox.width else cropBox.height
                result.add(buildPageData(pageIndex, displayWidth, displayHeight, rotation, stripper.positions))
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

        // Same idea as PDFTextStripper's duplicate suppression: PDFs often draw
        // the same glyph several times (fake bold, drop shadows, an invisible
        // OCR layer). Overriding processTextPosition() skips the base class's
        // filter, which produced doubled letters and garbage matches.
        private val seen = HashMap<String, TreeMap<Float, TreeSet<Float>>>()

        init {
            sortByPosition = true
        }

        fun reset() {
            positions.clear()
            seen.clear()
        }

        override fun processTextPosition(tp: TextPosition) {
            val unicode = tp.unicode
            if (unicode.isNullOrEmpty()) return
            val x = tp.x
            val y = tp.y
            val tolerance = (tp.width / unicode.length / 3.0f).coerceAtLeast(0.5f)
            val byX = seen.getOrPut(unicode) { TreeMap() }
            for (ys in byX.subMap(x - tolerance, true, x + tolerance, true).values) {
                if (ys.subSet(y - tolerance, true, y + tolerance, true).isNotEmpty()) return
            }
            byX.getOrPut(x) { TreeSet() }.add(y)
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

        // x/y are already page-rotation adjusted with 0,0 at the displayed
        // page's upper left, and y grows downward, so grouping by ascending y
        // is top→bottom reading order. The older code sorted by yDirAdj
        // descending, which is bottom→top and fused the end of one line with
        // the start of the one above it — the source of "words" that are not
        // actually in the PDF.
        val byY = rawGlyphs.sortedBy { it.y }
        val lines = mutableListOf<MutableList<TextPosition>>()
        var current: MutableList<TextPosition>? = null
        var currentY = 0f
        for (glyph in byY) {
            val y = glyph.y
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
            line.sortBy { it.x }
        }

        val text = StringBuilder()
        val charPositions = ArrayList<TextPosition?>()
        val lineBreaks = HashSet<Int>()

        lines.forEachIndexed { lineIdx, line ->
            // Lines are already sorted top→bottom; emit them in that order.
            var previousEnd = Float.NEGATIVE_INFINITY
            for (glyph in line) {
                val x0 = glyph.x
                val x1 = x0 + glyph.width
                val gap = x0 - previousEnd
                val spaceWidth = glyph.widthOfSpace
                val space = if (spaceWidth.isFinite() && spaceWidth > 0f) {
                    spaceWidth
                } else {
                    glyph.height * 0.3f
                }
                when {
                    previousEnd == Float.NEGATIVE_INFINITY -> Unit
                    // A y-chunk can span several columns or a header and body;
                    // a gap far wider than a word space is a real break, not a
                    // space, otherwise phrases match across unrelated text.
                    gap > (space * 8f).coerceAtLeast(glyph.height * 1.5f) -> {
                        text.append('\n')
                        lineBreaks.add(text.length - 1)
                        charPositions.add(null)
                    }
                    // Justified text has gaps narrower than one font size, so
                    // compare against the font's own space width.
                    gap > space * 0.6f -> {
                        text.append(' ')
                        charPositions.add(null)
                    }
                }
                // A single glyph can be several characters (ligatures such as
                // "fi"). Every character needs its own entry or all following
                // indices shift and highlights land on the wrong words.
                val unicode = glyph.unicode
                if (!unicode.isNullOrEmpty()) {
                    for (ch in unicode) {
                        text.append(ch)
                        charPositions.add(glyph)
                    }
                }
                if (x1 > previousEnd) previousEnd = x1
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
     * touched. Coordinates are normalized 0..1 with y measured down from the
     * top of the page, matching Flutter's coordinate space.
     *
     * TextPosition.x/y are page-rotation adjusted with 0,0 at the upper left;
     * y is the baseline of the glyph and heightDir is the font's bounding-box
     * height. Treating y as a bottom edge flipped every highlight to the wrong
     * part of the page. The box is split around the baseline (ascender above,
     * descender below) so it hugs the text instead of sitting high.
     */
    private fun rectForRange(page: PageData, range: IntRange): List<FloatArray> {
        val w = page.width
        val h = page.height
        if (w <= 0f || h <= 0f) return emptyList()

        data class Accumulator(
            var minX: Float,
            var maxX: Float,
            var minYTop: Float,
            var maxYBottom: Float,
        )

        var currentLineY: Float? = null
        var current = Accumulator(Float.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY, Float.POSITIVE_INFINITY, Float.NEGATIVE_INFINITY)
        var touched = false
        val out = mutableListOf<FloatArray>()

        fun flush() {
            if (touched) {
                val left = (current.minX / w).coerceIn(0f, 1f)
                val top = (current.minYTop / h).coerceIn(0f, 1f)
                val right = (current.maxX / w).coerceIn(0f, 1f)
                val bottom = (current.maxYBottom / h).coerceIn(0f, 1f)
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
            val baseline = glyph.y
            if (currentLineY == null || kotlin.math.abs(baseline - currentLineY!!) > (glyph.height * 0.6f).coerceAtLeast(2f)) {
                flush()
                currentLineY = baseline
            }
            val x0 = glyph.x
            val x1 = x0 + glyph.width
            val box = glyph.heightDir.takeIf { it.isFinite() && it > 0f } ?: glyph.height
            val yTop = baseline - box * 0.8f
            val yBottom = baseline + box * 0.2f
            if (x0 < current.minX) current.minX = x0
            if (x1 > current.maxX) current.maxX = x1
            if (yTop < current.minYTop) current.minYTop = yTop
            if (yBottom > current.maxYBottom) current.maxYBottom = yBottom
            touched = true
        }
        flush()
        return out
    }
}
