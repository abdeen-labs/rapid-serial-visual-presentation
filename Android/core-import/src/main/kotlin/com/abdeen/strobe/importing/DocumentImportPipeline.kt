package com.abdeen.strobe.importing

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import com.abdeen.strobe.engine.TextCleaningLevel
import com.abdeen.strobe.engine.WordComplexityAnalyzer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File

object DocumentImportPipeline {
    const val MAX_PLAIN_TEXT_BYTES = 64L * 1024 * 1024
    val MARKDOWN_EXTENSIONS = setOf("md", "markdown", "mdown", "mkd", "mkdn", "mdwn")
    val HTML_EXTENSIONS = setOf("html", "htm", "xhtml", "xht", "xhtm")

    fun resolveSourceType(fileName: String, mimeType: String? = null): DocumentSourceType {
        val mime = mimeType?.lowercase().orEmpty()
        when {
            mime == "application/pdf" -> return DocumentSourceType.PDF
            mime == "application/epub+zip" -> return DocumentSourceType.EPUB
            mime == "application/vnd.openxmlformats-officedocument.wordprocessingml.document" ->
                return DocumentSourceType.DOCX
            mime == "application/rtf" || mime == "text/rtf" -> return DocumentSourceType.RTF
            mime == "text/html" || mime == "application/xhtml+xml" -> return DocumentSourceType.HTML
            mime == "text/markdown" || mime == "text/x-markdown" -> return DocumentSourceType.MARKDOWN
        }
        val ext = fileName.substringAfterLast('.', "").lowercase()
        return when {
            ext == "pdf" -> DocumentSourceType.PDF
            ext == "epub" -> DocumentSourceType.EPUB
            ext == "docx" -> DocumentSourceType.DOCX
            ext == "rtf" -> DocumentSourceType.RTF
            ext in HTML_EXTENSIONS -> DocumentSourceType.HTML
            ext in MARKDOWN_EXTENSIONS -> DocumentSourceType.MARKDOWN
            ext == "txt" || ext == "text" || mime.startsWith("text/plain") -> DocumentSourceType.PLAIN_TEXT
            else -> DocumentSourceType.UNKNOWN
        }
    }

    fun resolveTitle(metadataTitle: String?, fileName: String): String {
        val trimmed = metadataTitle?.trim()
        if (!trimmed.isNullOrEmpty()) return trimmed
        val base = fileName.substringBeforeLast('.')
        return base.replace('_', ' ').replace('-', ' ').replace('.', ' ')
            .replace(Regex("""\s+"""), " ")
            .trim()
            .split(' ')
            .filter { it.isNotEmpty() }
            .joinToString(" ") { w -> w.replaceFirstChar { it.uppercaseChar() } }
            .ifEmpty { fileName }
    }

    fun displayNameForUri(context: Context, uri: Uri): String {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) c.getString(idx)?.let { if (it.isNotBlank()) return it }
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/') ?: "document"
    }

    suspend fun importUri(
        context: Context,
        uri: Uri,
        cleaningLevel: TextCleaningLevel = TextCleaningLevel.STANDARD,
    ): Pair<String, ImportResult> = withContext(Dispatchers.IO) {
        val name = displayNameForUri(context, uri)
        val mime = context.contentResolver.getType(uri)
        val type = resolveSourceType(name, mime)
        if (type == DocumentSourceType.UNKNOWN) {
            throw DocumentImportException.UnsupportedFileType(name)
        }
        val tmp = File.createTempFile("strobe_import_", ".${name.substringAfterLast('.', "bin")}", context.cacheDir)
        try {
            context.contentResolver.openInputStream(uri)?.use { inp ->
                tmp.outputStream().use { out -> inp.copyTo(out) }
            } ?: throw DocumentImportException.NoReadableText()
            name to importFile(context, tmp, name, mime, cleaningLevel)
        } finally {
            tmp.delete()
        }
    }

    suspend fun importFile(
        context: Context,
        file: File,
        originalName: String = file.name,
        mimeType: String? = null,
        cleaningLevel: TextCleaningLevel = TextCleaningLevel.STANDARD,
    ): ImportResult = withContext(Dispatchers.IO) {
        val type = resolveSourceType(originalName, mimeType)
        val raw = when (type) {
            DocumentSourceType.PDF -> PdfTextExtractor.extract(context, file, cleaningLevel)
            DocumentSourceType.EPUB -> EpubTextExtractor.extract(file, cleaningLevel)
            DocumentSourceType.DOCX -> DocxTextExtractor.extract(file)
            DocumentSourceType.RTF -> RtfTextExtractor.extract(file.readBytes())
            DocumentSourceType.HTML -> HtmlTextExtractor.extract(TextDecoding.decodeMarkup(file.readBytes()), cleaningLevel)
            DocumentSourceType.MARKDOWN -> MarkdownTextExtractor.extract(readBoundedText(file))
            DocumentSourceType.PLAIN_TEXT -> {
                val decoded = PlainTextParagraphs.normalizeLineEnds(readBoundedText(file))
                val cleaned = TextCleaner.cleanText(decoded, cleaningLevel)
                val (words, blockEnds) = PlainTextParagraphs.tokenize(cleaned)
                ImportResult(words, FloatArray(0), emptyList(), DocumentSourceType.PLAIN_TEXT, null, blockEnds)
            }
            DocumentSourceType.UNKNOWN -> throw DocumentImportException.UnsupportedFileType(originalName)
        }
        if (raw.words.isEmpty()) throw DocumentImportException.NoReadableText()
        val complexity = WordComplexityAnalyzer.analyzeComplexity(raw.words)
        val lang = detectLanguageHint(raw.words)
        raw.copy(complexityScores = complexity, languageHint = lang)
    }

    suspend fun importPlainText(
        text: String,
        title: String? = null,
        cleaningLevel: TextCleaningLevel = TextCleaningLevel.STANDARD,
    ): ImportResult = withContext(Dispatchers.IO) {
        val normalized = PlainTextParagraphs.normalizeLineEnds(text)
        val cleaned = TextCleaner.cleanText(normalized, cleaningLevel)
        val (words, blockEnds) = PlainTextParagraphs.tokenize(cleaned)
        if (words.isEmpty()) throw DocumentImportException.NoReadableText()
        val complexity = WordComplexityAnalyzer.analyzeComplexity(words)
        ImportResult(
            words = words,
            complexityScores = complexity,
            chapters = emptyList(),
            sourceType = DocumentSourceType.PLAIN_TEXT,
            title = title?.trim()?.takeIf { it.isNotEmpty() },
            blockEnds = blockEnds,
            languageHint = detectLanguageHint(words),
        )
    }

    suspend fun importArticleUrl(
        url: String,
        cleaningLevel: TextCleaningLevel = TextCleaningLevel.STANDARD,
    ): Pair<String, ImportResult> = withContext(Dispatchers.IO) {
        val normalized = WebArticleFetcher.extractUrl(url)
            ?: throw IllegalArgumentException("Please enter a valid web address.")
        val html = WebArticleFetcher.fetchHtml(normalized)
        val parsed = HtmlTextExtractor.extract(html, cleaningLevel)
        if (parsed.words.isEmpty()) throw DocumentImportException.NoReadableText()
        val complexity = WordComplexityAnalyzer.analyzeComplexity(parsed.words)
        normalized to parsed.copy(complexityScores = complexity, languageHint = detectLanguageHint(parsed.words))
    }

    private fun readBoundedText(file: File): String {
        if (file.length() > MAX_PLAIN_TEXT_BYTES) throw DocumentImportException.NoReadableText()
        return TextDecoding.decode(file.readBytes())
    }

    /** Lightweight offline language guess for gating NeuTTS Mini 1 / Kokoro-82M voices. */
    fun detectLanguageHint(words: List<String>): String {
        val sample = words.take(150).joinToString(" ")
        var ja = 0; var ko = 0; var zh = 0
        for (cp in sample.codePoints().toArray()) {
            when (cp) {
                in 0x3040..0x30FF -> ja++
                in 0xAC00..0xD7AF -> ko++
                in 0x4E00..0x9FFF -> zh++
            }
        }
        if (ja > 3) return "ja"
        if (ko > 3) return "ko"
        if (zh > 5) return "zh"
        val lowerTokens = words.take(200).map { it.lowercase().trim { c -> !c.isLetter() } }.toSet()
        val scores = mapOf(
            "en" to listOf("the", "and", "of", "to", "in", "that", "is", "was"),
            "fr" to listOf("le", "la", "les", "de", "des", "est", "une", "pour"),
            "de" to listOf("der", "die", "das", "und", "ist", "ein", "nicht", "mit"),
            "es" to listOf("el", "la", "los", "las", "de", "que", "es", "por"),
            "pt" to listOf("o", "a", "os", "as", "de", "que", "para", "com"),
            "it" to listOf("il", "lo", "la", "gli", "di", "che", "non", "per"),
        )
        return scores.maxByOrNull { (_, sw) -> sw.count { it in lowerTokens } }
            ?.takeIf { (_, sw) -> sw.count { it in lowerTokens } >= 2 }
            ?.key ?: "en"
    }
}

object LikelyDuplicates {
    data class CandidatePair(val firstId: String, val secondId: String) {
        val key: String get() = listOf(firstId, secondId).sorted().joinToString("|")
    }

    data class DocMeta(val id: String, val title: String, val fileName: String, val wordCount: Int)

    fun find(docs: List<DocMeta>, keptPairKeys: Set<String>): List<CandidatePair> {
        val out = ArrayList<CandidatePair>()
        for (i in docs.indices) {
            for (j in i + 1 until docs.size) {
                val a = docs[i]
                val b = docs[j]
                if (a.fileName == "Pasted Text" || b.fileName == "Pasted Text") continue
                val pair = CandidatePair(a.id, b.id)
                if (pair.key in keptPairKeys) continue
                val sameTitle = a.title.lowercase().trim() == b.title.lowercase().trim()
                val sameFile = a.fileName.lowercase().trim() == b.fileName.lowercase().trim()
                val maxLen = maxOf(a.wordCount, b.wordCount).coerceAtLeast(1)
                val diffFrac = kotlin.math.abs(a.wordCount - b.wordCount).toDouble() / maxLen.toDouble()
                if ((sameTitle || sameFile) && diffFrac <= 0.2) {
                    out.add(pair)
                }
            }
        }
        return out
    }
}
