package com.abdeen.strobe.importing

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import com.abdeen.strobe.engine.BlockEnds
import com.abdeen.strobe.engine.Chapter
import com.abdeen.strobe.engine.TextCleaningLevel
import com.abdeen.strobe.engine.Tokenizer
import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.interactive.documentnavigation.outline.PDOutlineItem
import com.tom_roush.pdfbox.text.PDFTextStripper
import com.tom_roush.pdfbox.text.TextPosition
import java.io.File

/**
 * PDF extractor built on PdfBox-Android + Android PdfRenderer (no OCR).
 * Improvements over upstream iOS PDFTextExtractor:
 * 1. Emits heuristic paragraph/heading blockEnds using Y-coordinate line gaps.
 * 2. Preserves multiple outline items sharing the same page (e.g., Part I + Chapter 1).
 * 3. Uses sortByPosition = true to improve multi-column reading order.
 */
object PdfTextExtractor {
    const val MAX_PROCESSED_PAGES = 20_000

    /** One line of text as laid out on the page. */
    private class Line(val text: String, val y: Float, val fontSize: Float)

    /** Collects a page's lines with their position and size. */
    private class LineStripper : PDFTextStripper() {
        private val lines = ArrayList<Line>()
        private val fragments = ArrayList<Pair<String, List<TextPosition>>>()

        init {
            sortByPosition = true
        }

        fun linesOf(pdf: PDDocument, page: Int): List<Line> {
            lines.clear()
            fragments.clear()
            startPage = page
            endPage = page
            runCatching { getText(pdf) }
            endLine()
            return lines.toList()
        }

        override fun writeString(text: String?, textPositions: MutableList<TextPosition>?) {
            if (!text.isNullOrEmpty() && !textPositions.isNullOrEmpty()) {
                fragments.add(text to textPositions.toList())
            }
        }

        // Fragments are joined in endLine, which decides where words end.
        override fun writeWordSeparator() = Unit

        override fun writeLineSeparator() = endLine()

        private fun endLine() {
            if (fragments.isEmpty()) return
            val positions = fragments.flatMap { it.second }
            val size = positions.groupingBy { it.fontSizeInPt }.eachCount().maxByOrNull { it.value }!!.key
            val parts = fragments.map { (text, glyphs) -> withoutNoteMark(text, glyphs, size) }
            val text = joinFragments(parts).trim()
            if (text.isNotEmpty()) lines.add(Line(text, positions.first().yDirAdj, size))
            fragments.clear()
        }

        /** Drops a superscript note number after a word or its punctuation (`mind.²`). */
        private fun withoutNoteMark(text: String, glyphs: List<TextPosition>, lineSize: Float): String {
            val mark = glyphs.takeLastWhile { g ->
                g.fontSizeInPt < lineSize * 0.75f && g.unicode.orEmpty().all { it.isDigit() }
            }.joinToString("") { it.unicode.orEmpty() }
            if (mark.isEmpty() || !text.endsWith(mark)) return text
            val rest = text.dropLast(mark.length)
            return if (rest.isEmpty() || rest.last().isDigit()) text else rest
        }

        /**
         * Letter-spaced capitals (`T H E  E N D`) arrive as one fragment a letter,
         * where only a real space glyph separates words.
         */
        private fun joinFragments(parts: List<String>): String {
            val short = parts.count { it.trim().length <= 2 }
            val isLetterSpaced = parts.size >= 3 && short >= (if (parts.size == 3) 3.0 else parts.size * 0.8) &&
                parts.none { p -> p.any { it.isLowerCase() } } && parts.any { p -> p.any { it.isLetter() } }
            return parts.joinToString(if (isLetterSpaced) "" else " ").replace(SPACES, " ")
        }
    }

    fun extract(
        context: Context,
        file: File,
        cleaningLevel: TextCleaningLevel = TextCleaningLevel.STANDARD,
    ): ImportResult {
        PDFBoxResourceLoader.init(context.applicationContext)
        val doc = try {
            PDDocument.load(file)
        } catch (e: com.tom_roush.pdfbox.pdmodel.encryption.InvalidPasswordException) {
            throw DocumentImportException.PdfPasswordProtected()
        } catch (e: Throwable) {
            throw DocumentImportException.PdfLoadFailed(e.message ?: "unknown error")
        }

        return doc.use { pdf ->
            if (pdf.isEncrypted) {
                throw DocumentImportException.PdfPasswordProtected()
            }
            val info = pdf.documentInformation
            val title = info?.title?.trim()?.takeIf { it.isNotEmpty() }
            val author = AuthorNames.clean(
                rawList = listOfNotNull(info?.author),
                softwareHints = listOf(info?.creator, info?.producer),
            )

            val pageCount = minOf(pdf.numberOfPages, MAX_PROCESSED_PAGES)
            val stripper = LineStripper()
            val pages = List(pageCount) { stripper.linesOf(pdf, it + 1) }
            val outline = readOutline(pdf, pageCount)
            val chapterPages = outline.map { it.second }.toSet()

            val words = ArrayList<String>(pageCount * 250)
            val blockEnds = BlockEnds.Builder()
            val pageWordOffsets = IntArray(pageCount)
            val paragraph = StringBuilder()

            fun endParagraph() {
                val carry = ArrayDeque<String>()
                val before = words.size
                Tokenizer.appendTokenizedText(paragraph.toString(), words, carry, startsBlock = true)
                words.addAll(carry)
                if (words.size > before) blockEnds.mark(words.lastIndex, BlockEnds.Kind.BLOCK)
                paragraph.setLength(0)
            }

            // With typographic hyphens (U+2010) at line ends, a plain hyphen there is the word's own.
            val marksSoftBreaks = pages.any { page -> page.any { it.text.endsWith(SOFT_BREAK) } }
            keptLines(pages, outline, title, cleaningLevel).forEachIndexed { idx, lines ->
                // A paragraph runs on across pages, but never into a new chapter.
                if (idx in chapterPages) endParagraph()
                pageWordOffsets[idx] = words.size
                val lineGap = medianGap(lines)
                lines.forEachIndexed { i, line ->
                    val previous = lines.getOrNull(i - 1)
                    if (previous != null && startsParagraph(previous, line, lineGap)) endParagraph()
                    when {
                        paragraph.isEmpty() -> Unit
                        paragraph.endsWith(SOFT_BREAK) && paragraph.dropLast(1).lastOrNull()?.isLetter() == true ->
                            paragraph.setLength(paragraph.length - 1)
                        marksSoftBreaks && paragraph.endsWith('-') && !paragraph.endsWith(" -") -> Unit
                        // A range broken after its dash (`1.2–4`)
                        paragraph.endsWith('–') && paragraph.dropLast(1).lastOrNull()?.isDigit() == true -> Unit
                        else -> paragraph.append('\n')
                    }
                    paragraph.append(line.text)
                }
            }
            endParagraph()

            val chapters = chapters(outline, pageWordOffsets, words.size)
            val firstPageWordCount = pages.firstOrNull()?.sumOf { line -> line.text.split(' ').count { it.isNotEmpty() } } ?: 0
            val cover = renderFirstPageCover(file, firstPageWordCount)

            ImportResult(
                words = words,
                complexityScores = FloatArray(0), // computed by DocumentImportPipeline
                chapters = chapters,
                sourceType = DocumentSourceType.PDF,
                title = title,
                blockEnds = blockEnds.build(),
                coverJpeg = cover,
                author = author,
            )
        }
    }

    private const val SOFT_BREAK = '\u2010'
    private val SPACES = Regex("""\s+""")

    /** A page's lines without page numbers, running heads, and other boilerplate. */
    private fun keptLines(
        pages: List<List<Line>>,
        outline: List<Pair<String, Int>>,
        title: String?,
        level: TextCleaningLevel,
    ): List<List<Line>> {
        if (level == TextCleaningLevel.NONE) return pages
        val cleaned = TextCleaner.cleanLines(pages.map { page -> page.map { it.text } }, level)
            .mapIndexed { p, keep -> pages[p].filterIndexed { i, _ -> keep[i] } }

        // Chapter titles head only their own chapter's pages, too few for TextCleaner to notice.
        val edgeCounts = cleaned.flatMap { page -> setOfNotNull(page.firstOrNull(), page.lastOrNull()).map { headKey(it.text) }.distinct() }
            .groupingBy { it }.eachCount()
        val titles = (outline.map { it.first } + listOfNotNull(title)).map(::headKey).toSet()
        val chapterPages = outline.map { it.second }.toSet()
        fun isRunningHead(line: Line): Boolean {
            val key = headKey(line.text)
            return key.length >= 3 && (key in titles || (edgeCounts[key] ?: 0) >= 3)
        }
        return cleaned.mapIndexed { p, page ->
            if (p in chapterPages || page.size < 2) return@mapIndexed page
            // A running head stands clear of the text; a heading or a last line doesn't.
            val clear = (medianGap(page) ?: 0f) * 1.8f
            val from = if (page[1].y - page[0].y > clear && isRunningHead(page[0])) 1 else 0
            val end = page.size - 1
            val to = if (end > from && page[end].y - page[end - 1].y > clear && isRunningHead(page[end])) end else page.size
            page.subList(from, to)
        }
    }

    /** A line's letters alone, so spacing, case, and page or chapter numbers don't matter. */
    private fun headKey(text: String): String = text.filter { it.isLetter() }.uppercase()

    private fun medianGap(lines: List<Line>): Float? {
        val gaps = lines.zipWithNext { a, b -> b.y - a.y }.filter { it > 0f }.sorted()
        return if (gaps.size >= 3) gaps[gaps.size / 2] else null
    }

    private fun startsParagraph(previous: Line, line: Line, lineGap: Float?): Boolean {
        val gap = line.y - previous.y
        val larger = maxOf(previous.fontSize, line.fontSize)
        val isResized = minOf(previous.fontSize, line.fontSize) < larger * 0.8f
        return isResized || gap > (lineGap?.times(1.2f) ?: (larger * 1.55f))
    }

    /** Every outline title with the index of the page it opens, in reading order. */
    private fun readOutline(pdf: PDDocument, pageCount: Int): List<Pair<String, Int>> {
        val root = pdf.documentCatalog?.documentOutline ?: return emptyList()
        val entries = ArrayList<Pair<String, Int>>()
        val stack = ArrayDeque<PDOutlineItem>()
        fun push(last: PDOutlineItem?) {
            var item = last
            while (item != null && entries.size + stack.size < 100_000) {
                stack.addLast(item)
                item = item.previousSibling
            }
        }
        push(root.lastChild)
        var visited = 0
        while (stack.isNotEmpty() && visited++ < 100_000) {
            val item = stack.removeLast()
            val label = item.title?.trim()
            if (!label.isNullOrEmpty()) {
                val page = runCatching { item.findDestinationPage(pdf) }.getOrNull()
                val pageIdx = if (page != null) pdf.pages.indexOf(page) else -1
                if (pageIdx in 0 until pageCount) entries.add(label to pageIdx)
            }
            push(item.lastChild)
        }
        return entries
    }

    /**
     * Retains multiple outline entries landing on the same page (unlike upstream Strobe,
     * which deduplicated by wordIndex and dropped sub-headings like "Chapter 1" under "Part I").
     * Only exact (wordIndex, normalizedTitle) duplicates are dropped.
     */
    private fun chapters(outline: List<Pair<String, Int>>, pageOffsets: IntArray, wordCount: Int): List<Chapter> =
        outline.map { (title, page) -> Chapter(title, pageOffsets[page]) }
            .filter { it.wordIndex < wordCount }
            .sortedBy { it.wordIndex }
            .distinctBy { it.wordIndex to it.title.lowercase() }

    private fun renderFirstPageCover(file: File, firstPageWords: Int): ByteArray? {
        if (firstPageWords > CoverImage.MAX_COVER_WORDS) return null
        return runCatching {
            ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { pfd ->
                PdfRenderer(pfd).use { renderer ->
                    if (renderer.pageCount <= 0) return null
                    renderer.openPage(0).use { page ->
                        val scale = minOf(
                            CoverImage.MAX_WIDTH.toFloat() / page.width.coerceAtLeast(1),
                            CoverImage.MAX_HEIGHT.toFloat() / page.height.coerceAtLeast(1),
                        )
                        val w = (page.width * scale).toInt().coerceAtLeast(1)
                        val h = (page.height * scale).toInt().coerceAtLeast(1)
                        val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                        bmp.eraseColor(Color.WHITE)
                        page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        try {
                            if (CoverImage.looksLikeCover(bmp, firstPageWords)) {
                                CoverImage.compressJpeg(bmp)
                            } else null
                        } finally {
                            bmp.recycle()
                        }
                    }
                }
            }
        }.getOrNull()
    }
}
