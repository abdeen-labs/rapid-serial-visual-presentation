package com.abdeen.strobe.importing

import com.abdeen.strobe.engine.BlockEnds
import com.abdeen.strobe.engine.Chapter
import com.abdeen.strobe.engine.Tokenizer
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction

data class ImportResult(
    val words: List<String>,
    val complexityScores: FloatArray,
    val chapters: List<Chapter>,
    val sourceType: DocumentSourceType,
    val title: String?,
    val blockEnds: BlockEnds = BlockEnds.NONE,
    val coverJpeg: ByteArray? = null,
    val author: String? = null,
    val languageHint: String = "en",
)

enum class DocumentSourceType {
    PDF, EPUB, PLAIN_TEXT, MARKDOWN, DOCX, RTF, HTML, UNKNOWN
}

sealed class DocumentImportException(message: String) : Exception(message) {
    class UnsupportedFileType(name: String) : DocumentImportException("Unsupported file type: $name")
    class EpubExtractionFailed(detail: String) : DocumentImportException("Could not read EPUB: $detail")
    class EpubDrmProtected : DocumentImportException("This EPUB is DRM-protected and cannot be imported.")
    class PdfLoadFailed(detail: String) : DocumentImportException("Could not open PDF: $detail")
    class PdfPasswordProtected : DocumentImportException("This PDF is password-protected and cannot be imported.")
    class WordExtractionFailed(detail: String) : DocumentImportException("Could not read DOCX: $detail")
    class NoReadableText : DocumentImportException("No readable text was found in this document.")
}

object TextDecoding {
    private val XML_ENC = Regex("""<\?xml[^>]*encoding=["']([^"']+)["']""", RegexOption.IGNORE_CASE)
    private val META_CHARSET = Regex("""<meta[^>]*charset=["']?([^"'\s/>;]+)""", RegexOption.IGNORE_CASE)

    fun decode(bytes: ByteArray): String {
        if (bytes.isEmpty()) return ""
        detectBom(bytes)?.let { (cs, skip) ->
            return String(bytes, skip, bytes.size - skip, cs)
        }
        decodeStrictUtf8(bytes)?.let { return it }
        // Heuristic UTF-16 without BOM
        if (bytes.size >= 4) {
            val evenNulls = (0 until minOf(bytes.size, 256) step 2).count { bytes[it] == 0.toByte() }
            val oddNulls = (1 until minOf(bytes.size, 256) step 2).count { bytes[it] == 0.toByte() }
            val samplePairs = minOf(bytes.size, 256) / 2
            if (oddNulls > samplePairs * 0.6) return String(bytes, Charsets.UTF_16LE)
            if (evenNulls > samplePairs * 0.6) return String(bytes, Charsets.UTF_16BE)
        }
        // Fallback to Windows-1252 for Western legacy text files if valid, else lossy UTF-8
        return runCatching {
            val decoder = Charset.forName("windows-1252").newDecoder()
                .onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT)
            val decoded = decoder.decode(ByteBuffer.wrap(bytes)).toString()
            if (decoded.count { it.code in 0x00..0x08 } == 0) decoded else String(bytes, Charsets.UTF_8)
        }.getOrElse { String(bytes, Charsets.UTF_8) }
    }

    fun decodeMarkup(bytes: ByteArray): String {
        if (bytes.isEmpty()) return ""
        detectBom(bytes)?.let { (cs, skip) ->
            return String(bytes, skip, bytes.size - skip, cs)
        }
        decodeStrictUtf8(bytes)?.let { return it }
        val head = String(bytes, 0, minOf(bytes.size, 2048), Charsets.ISO_8859_1)
        val declared = XML_ENC.find(head)?.groupValues?.get(1)
            ?: META_CHARSET.find(head)?.groupValues?.get(1)
        if (declared != null) {
            runCatching { Charset.forName(declared) }.getOrNull()?.let { cs ->
                return String(bytes, cs)
            }
        }
        return decode(bytes)
    }

    private fun detectBom(bytes: ByteArray): Pair<Charset, Int>? = when {
        bytes.size >= 3 && bytes[0] == 0xEF.toByte() && bytes[1] == 0xBB.toByte() && bytes[2] == 0xBF.toByte() ->
            Charsets.UTF_8 to 3
        bytes.size >= 2 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xFE.toByte() ->
            Charsets.UTF_16LE to 2
        bytes.size >= 2 && bytes[0] == 0xFE.toByte() && bytes[1] == 0xFF.toByte() ->
            Charsets.UTF_16BE to 2
        else -> null
    }

    private fun decodeStrictUtf8(bytes: ByteArray): String? = try {
        Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
            .decode(ByteBuffer.wrap(bytes))
            .toString()
    } catch (_: CharacterCodingException) {
        null
    }
}

object GutenbergBoilerplate {
    private val START = Regex("""\*{3}\s*START OF (?:THE|THIS) PROJECT GUTENBERG EBOOK[^\n]*\*{3}""", RegexOption.IGNORE_CASE)
    private val END = Regex("""\*{3}\s*END OF (?:THE|THIS) PROJECT GUTENBERG EBOOK[^\n]*\*{3}""", RegexOption.IGNORE_CASE)

    fun strip(text: String): String {
        val startMatch = START.find(text) ?: return text
        val endMatch = END.find(text, startMatch.range.last + 1) ?: return text
        if (startMatch.range.first > 20_000) return text
        val before = text.substring(0, startMatch.range.last + 1)
        val after = text.substring(endMatch.range.first)
        if (!before.contains("Gutenberg", ignoreCase = true) || !after.contains("Gutenberg", ignoreCase = true)) {
            return text
        }
        return text.substring(startMatch.range.last + 1, endMatch.range.first).trim()
    }
}

object PlainTextParagraphs {
    fun normalizeLineEnds(text: String): String =
        text.replace("\r\n", "\n").replace('\r', '\n')

    fun tokenize(text: String): Pair<List<String>, BlockEnds> {
        val words = ArrayList<String>()
        val blocks = BlockEnds.Builder()
        val carry = ArrayDeque<String>()
        val paragraphs = text.split(Regex("""\n\s*\n+"""))
        for (para in paragraphs) {
            val trimmed = para.trim()
            if (trimmed.isEmpty()) continue
            val before = words.size
            Tokenizer.appendTokenizedText(trimmed, words, carry, startsBlock = true)
            while (carry.isNotEmpty()) words.add(carry.removeFirst())
            if (words.size > before) {
                blocks.mark(words.lastIndex, BlockEnds.Kind.BLOCK)
            }
        }
        return words to blocks.build()
    }
}

object AuthorNames {
    private val JUNK = setOf("unknown", "author", "admin", "administrator", "user", "owner", "untitled", "none", "n/a")
    private val SOFTWARE = listOf(
        "calibre", "adobe", "indesign", "microsoft", "word", "libreoffice", "openoffice",
        "google docs", "latex", "pdftex", "xelatex", "lualatex", "wkhtmltopdf", "chrome",
        "safari", "firefox", "quartz", "ghostscript", "pandoc", "scrivener", "reportlab",
    )

    fun clean(rawList: List<String>, softwareHints: List<String?> = emptyList()): String? {
        val softwareLower = softwareHints.filterNotNull().map { it.lowercase() }
        val names = rawList.flatMap { it.split(";", "\n") }
            .mapNotNull { normalizeOne(it, softwareLower) }
            .distinct()
        return when {
            names.isEmpty() -> null
            names.size == 1 -> names[0]
            names.size == 2 -> "${names[0]} and ${names[1]}"
            names.size == 3 -> "${names[0]}, ${names[1]}, and ${names[2]}"
            else -> "${names[0]}, ${names[1]}, ${names[2]}, and others"
        }
    }

    fun webByline(raw: String?): String? {
        if (raw.isNullOrBlank()) return null
        val cleaned = raw.replace(Regex("""^\s*(?:by|written by|author:)\s+""", RegexOption.IGNORE_CASE), "")
        return clean(listOf(cleaned))
    }

    private fun normalizeOne(raw: String, softwareLower: List<String>): String? {
        var name = raw.trim().replace(Regex("""\s+"""), " ")
        if (name.length < 2 || name.length > 80) return null
        val lower = name.lowercase()
        if (lower in JUNK) return null
        if (lower.startsWith("http") || lower.contains('@') || lower.contains('\\') || lower.contains('/')) return null
        if (SOFTWARE.any { lower.contains(it) }) return null
        if (softwareLower.any { it.isNotBlank() && (lower == it || lower.contains(it)) }) return null
        // Turn "Austen, Jane" into "Jane Austen"
        val commaParts = name.split(',').map { it.trim() }
        if (commaParts.size == 2 && commaParts[0].isNotEmpty() && commaParts[1].isNotEmpty() &&
            !commaParts[1].lowercase().let { it == "jr." || it == "sr." || it == "jr" || it == "sr" || it == "phd" }
        ) {
            name = "${commaParts[1]} ${commaParts[0]}"
        }
        return name
    }
}
