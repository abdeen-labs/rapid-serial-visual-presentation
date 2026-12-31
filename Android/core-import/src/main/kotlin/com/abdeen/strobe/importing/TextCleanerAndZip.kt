package com.abdeen.strobe.importing

import com.abdeen.strobe.engine.TextCleaningLevel
import java.io.File
import java.io.InputStream
import java.util.zip.ZipFile

/**
 * Cleans extracted PDF / plain-text pages (page numbers, repeated headers/footers,
 * Gutenberg boilerplate, excessive whitespace).
 */
object TextCleaner {
    private val PAGE_NUMBER_ONLY = Regex("""^\s*(?:page\s+)?\d{1,5}(?:\s*(?:of|/)\s*\d{1,5})?\s*$""", RegexOption.IGNORE_CASE)
    private val ROMAN_PAGE = Regex("""^\s*[ivxlcdm]{1,7}\s*$""", RegexOption.IGNORE_CASE)
    private val DIGITS = Regex("""\d+""")
    private val NAV_CHROME = setOf("next", "previous", "prev", "home", "contents", "table of contents", "back to top")

    fun cleanPages(pages: List<String>, level: TextCleaningLevel): List<String> {
        if (level == TextCleaningLevel.NONE || pages.isEmpty()) return pages
        val lines = pages.map { PlainTextParagraphs.normalizeLineEnds(it).lines() }
        return cleanLines(lines, level).mapIndexed { p, keep ->
            lines[p].filterIndexed { i, _ -> keep[i] }.joinToString("\n") { it.ifBlank { "" } }
        }
    }

    /** Whether to keep each line of each page. */
    fun cleanLines(pages: List<List<String>>, level: TextCleaningLevel): List<BooleanArray> {
        if (level == TextCleaningLevel.NONE) return pages.map { page -> BooleanArray(page.size) { true } }

        // Detect cross-page running headers/footers appearing on >= 40% of pages (min 3).
        val repeated = if (pages.size >= 4) {
            val edgeCounts = HashMap<String, Int>()
            for (page in pages) {
                val lines = page.map { it.trim() }.filter { it.isNotEmpty() }
                val candidates = (lines.take(2) + lines.takeLast(2)).toSet()
                for (line in candidates) {
                    val key = line.replace(DIGITS, "#")
                    if (key.length in 3..80) {
                        edgeCounts[key] = (edgeCounts[key] ?: 0) + 1
                    }
                }
            }
            val threshold = maxOf(3, (pages.size * 0.4).toInt())
            edgeCounts.filterValues { it >= threshold }.keys
        } else emptySet()

        return pages.map { page -> BooleanArray(page.size) { keeps(page[it].trim(), repeated, level) } }
    }

    private fun keeps(line: String, repeated: Set<String>, level: TextCleaningLevel): Boolean = when {
        line.isEmpty() -> true
        line.replace(DIGITS, "#") in repeated -> false
        PAGE_NUMBER_ONLY.matches(line) -> false
        level != TextCleaningLevel.LIGHT && line.length <= 5 && ROMAN_PAGE.matches(line) -> false
        level == TextCleaningLevel.AGGRESSIVE && line.lowercase() in NAV_CHROME -> false
        else -> true
    }

    fun cleanText(text: String, level: TextCleaningLevel): String {
        if (level == TextCleaningLevel.NONE) return text
        val stripped = GutenbergBoilerplate.strip(text)
        return cleanPages(listOf(stripped), level).firstOrNull() ?: stripped
    }
}

/**
 * Bounded ZIP reader guarding EPUB/DOCX imports against zip bombs.
 */
object ZipSafe {
    const val MAX_ENTRIES = 10_000
    const val MAX_ENTRY_BYTES = 32L * 1024 * 1024 // 32 MB
    const val MAX_TOTAL_BYTES = 256L * 1024 * 1024 // 256 MB

    fun readAllEntries(file: File, allowExtensions: Set<String>? = null): Map<String, ByteArray> {
        ZipFile(file).use { zip ->
            val out = LinkedHashMap<String, ByteArray>()
            var total = 0L
            var count = 0
            val entries = zip.entries()
            while (entries.hasMoreElements()) {
                val entry = entries.nextElement()
                count++
                if (count > MAX_ENTRIES) throw IllegalStateException("Archive exceeds entry limit")
                if (entry.isDirectory) continue
                val name = entry.name.replace('\\', '/').trimStart('/')
                if (name.contains("..")) continue
                if (allowExtensions != null) {
                    val ext = name.substringAfterLast('.', "").lowercase()
                    if (ext !in allowExtensions && !name.equals("META-INF/encryption.xml", ignoreCase = true) &&
                        !name.equals("META-INF/container.xml", ignoreCase = true)
                    ) continue
                }
                val bytes = zip.getInputStream(entry).use { readBounded(it, MAX_ENTRY_BYTES) }
                total += bytes.size
                if (total > MAX_TOTAL_BYTES) throw IllegalStateException("Archive exceeds expanded size limit")
                out[name] = bytes
            }
            return out
        }
    }

    private fun readBounded(stream: InputStream, limit: Long): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        val buf = ByteArray(16 * 1024)
        var total = 0L
        while (true) {
            val n = stream.read(buf)
            if (n <= 0) break
            total += n
            if (total > limit) throw IllegalStateException("Archive entry exceeds size limit")
            out.write(buf, 0, n)
        }
        return out.toByteArray()
    }
}
