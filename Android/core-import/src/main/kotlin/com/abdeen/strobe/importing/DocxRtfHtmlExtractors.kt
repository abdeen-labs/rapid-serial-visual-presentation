package com.abdeen.strobe.importing

import com.abdeen.strobe.engine.BlockEnds
import com.abdeen.strobe.engine.Chapter
import com.abdeen.strobe.engine.TextCleaningLevel
import com.abdeen.strobe.engine.Tokenizer
import okhttp3.OkHttpClient
import okhttp3.Request
import org.jsoup.Jsoup
import org.jsoup.parser.Parser
import java.io.File
import java.util.concurrent.TimeUnit

object DocxTextExtractor {
    fun extract(file: File): ImportResult {
        val entries = try {
            ZipSafe.readAllEntries(file, setOf("xml", "rels"))
        } catch (e: Exception) {
            throw DocumentImportException.WordExtractionFailed(e.message ?: "invalid archive")
        }
        val docBytes = entries["word/document.xml"]
            ?: throw DocumentImportException.WordExtractionFailed("Missing word/document.xml")
        val doc = Jsoup.parse(TextDecoding.decodeMarkup(docBytes), "", Parser.xmlParser())

        var title: String? = null
        var author: String? = null
        entries["docProps/core.xml"]?.let { coreBytes ->
            val core = Jsoup.parse(TextDecoding.decodeMarkup(coreBytes), "", Parser.xmlParser())
            title = core.selectFirst("dc|title, title")?.text()?.trim()?.takeIf { it.isNotEmpty() }
            author = AuthorNames.clean(listOfNotNull(core.selectFirst("dc|creator, creator")?.text()))
        }

        val words = ArrayList<String>()
        val chapters = ArrayList<Chapter>()
        val blockEnds = BlockEnds.Builder()
        val carry = ArrayDeque<String>()

        for (para in doc.select("w|body > w|p, w|tc w|p, body > p")) {
            val style = para.selectFirst("w|pPr > w|pStyle")?.attr("w:val")?.lowercase().orEmpty()
            val isHeading = style.startsWith("heading") || style.startsWith("title")
            // Drop deleted revisions (<w:del>) and field instructions (<w:instrText>)
            val textParts = StringBuilder()
            for (t in para.select("w|t")) {
                val parentDel = t.parents().any { it.tagName().equals("w:del", ignoreCase = true) }
                if (!parentDel) {
                    textParts.append(t.text())
                }
            }
            val text = textParts.toString().trim()
            if (text.isEmpty()) continue
            val start = words.size
            if (isHeading && text.length <= 140) chapters.add(Chapter(text, start))
            Tokenizer.appendTokenizedText(text, words, carry, startsBlock = true)
            while (carry.isNotEmpty()) words.add(carry.removeFirst())
            if (words.size > start) {
                val inCell = para.parents().any { it.tagName().equals("w:tc", ignoreCase = true) }
                blockEnds.mark(words.lastIndex, if (inCell) BlockEnds.Kind.CELL else BlockEnds.Kind.BLOCK)
            }
        }

        return ImportResult(
            words = words,
            complexityScores = FloatArray(0),
            chapters = chapters,
            sourceType = DocumentSourceType.DOCX,
            title = title,
            blockEnds = blockEnds.build(),
            author = author,
        )
    }
}

object RtfTextExtractor {
    fun extract(bytes: ByteArray): ImportResult {
        val raw = String(bytes, Charsets.ISO_8859_1)
        val out = StringBuilder(raw.length / 2)
        val skipGroups = setOf("fonttbl", "colortbl", "stylesheet", "info", "pict", "object", "header", "footer")
        var depth = 0
        var skipDepth = Int.MAX_VALUE
        var i = 0
        while (i < raw.length) {
            when (val ch = raw[i]) {
                '{' -> { depth++; i++ }
                '}' -> {
                    if (depth == skipDepth) skipDepth = Int.MAX_VALUE
                    depth = (depth - 1).coerceAtLeast(0)
                    i++
                }
                '\\' -> {
                    i++
                    if (i >= raw.length) break
                    val next = raw[i]
                    when {
                        next == '\\' || next == '{' || next == '}' -> {
                            if (depth < skipDepth) out.append(next)
                            i++
                        }
                        next == '\'' && i + 2 < raw.length -> {
                            val hex = raw.substring(i + 1, i + 3).toIntOrNull(16)
                            if (hex != null && depth < skipDepth) out.append(hex.toChar())
                            i += 3
                        }
                        next == '*' -> {
                            if (depth < skipDepth) skipDepth = depth
                            i++
                        }
                        next.isLetter() -> {
                            val start = i
                            while (i < raw.length && raw[i].isLetter()) i++
                            val word = raw.substring(start, i)
                            // Optional signed numeric parameter
                            if (i < raw.length && (raw[i] == '-' || raw[i].isDigit())) {
                                i++
                                while (i < raw.length && raw[i].isDigit()) i++
                            }
                            if (i < raw.length && raw[i] == ' ') i++
                            if (word in skipGroups && depth < skipDepth) {
                                skipDepth = depth
                            } else if (depth < skipDepth) {
                                when (word) {
                                    "par", "line", "pard" -> out.append("\n\n")
                                    "tab" -> out.append(' ')
                                    "emdash" -> out.append('—')
                                    "endash" -> out.append('–')
                                    "lquote", "rquote" -> out.append('’')
                                    "ldblquote" -> out.append('“')
                                    "rdblquote" -> out.append('”')
                                }
                            }
                        }
                        else -> i++
                    }
                }
                '\r', '\n' -> i++
                else -> {
                    if (depth < skipDepth) out.append(ch)
                    i++
                }
            }
        }
        val (words, blockEnds) = PlainTextParagraphs.tokenize(out.toString())
        return ImportResult(
            words = words,
            complexityScores = FloatArray(0),
            chapters = emptyList(),
            sourceType = DocumentSourceType.RTF,
            title = null,
            blockEnds = blockEnds,
        )
    }
}

object HtmlTextExtractor {
    fun extract(rawHtml: String, cleaningLevel: TextCleaningLevel = TextCleaningLevel.STANDARD): ImportResult {
        val doc = Jsoup.parse(rawHtml)
        val authorMeta = doc.selectFirst("meta[name=author]")?.attr("content")
        val titleTag = doc.title().trim().takeIf { it.isNotEmpty() }
        doc.select("script, style, noscript, nav, footer, header, aside, form, button").remove()
        if (cleaningLevel != TextCleaningLevel.NONE) {
            doc.select(".pg-header, .pg-footer, .pg-boilerplate, #pg-header, #pg-footer").forEach { el ->
                if (el.text().contains("Gutenberg", ignoreCase = true)) el.remove()
            }
        }
        val main = doc.selectFirst("main")
            ?: doc.select("article").singleOrNull()
            ?: doc.body()
        val h1 = main?.selectFirst("h1")?.text()?.trim()?.takeIf { it.isNotEmpty() }
        val title = when {
            h1 != null && titleTag != null && titleTag.contains(h1, ignoreCase = true) && titleTag.length > h1.length + 3 -> h1
            titleTag != null -> titleTag
            else -> h1
        }
        val words = ArrayList<String>()
        val chapters = ArrayList<Chapter>()
        val blockEnds = BlockEnds.Builder()
        val carry = ArrayDeque<String>()

        val blockTags = setOf("p", "h1", "h2", "h3", "h4", "li", "blockquote", "td", "th", "figcaption")
        val elements = main?.select(blockTags.joinToString(",")).orEmpty()
        for (el in elements) {
            if (el.children().any { it.tagName().lowercase() in blockTags }) continue
            val text = el.text().trim()
            if (text.isEmpty()) continue
            val start = words.size
            val tag = el.tagName().lowercase()
            if (tag == "h1" || tag == "h2") chapters.add(Chapter(text, start))
            Tokenizer.appendTokenizedText(text, words, carry, startsBlock = true)
            while (carry.isNotEmpty()) words.add(carry.removeFirst())
            if (words.size > start) {
                val kind = if (tag == "td" || tag == "th") BlockEnds.Kind.CELL else BlockEnds.Kind.BLOCK
                blockEnds.mark(words.lastIndex, kind)
            }
        }
        if (words.isEmpty() && main != null) {
            val fallback = main.text().trim()
            if (fallback.isNotEmpty()) {
                Tokenizer.appendTokenizedText(fallback, words, carry, startsBlock = true)
                while (carry.isNotEmpty()) words.add(carry.removeFirst())
            }
        }

        return ImportResult(
            words = words,
            complexityScores = FloatArray(0),
            chapters = chapters,
            sourceType = DocumentSourceType.HTML,
            title = title,
            blockEnds = blockEnds.build(),
            author = AuthorNames.webByline(authorMeta),
        )
    }
}

object WebArticleFetcher {
    private val client = OkHttpClient.Builder()
        .connectTimeout(15, TimeUnit.SECONDS)
        .readTimeout(25, TimeUnit.SECONDS)
        .followRedirects(true)
        .build()

    fun extractUrl(rawUrl: String): String? {
        val m = Regex("""https?://\S+""", RegexOption.IGNORE_CASE).find(rawUrl)
        return m?.value?.trimEnd('.', ',', ')', ']')
            ?: rawUrl.trim().takeIf { it.contains('.') && !it.contains(' ') }?.let { "https://$it" }
    }

    fun fetchHtml(url: String): String {
        val normalized = if (url.startsWith("http://")) url.replaceFirst("http://", "https://") else url
        val req = Request.Builder()
            .url(normalized)
            .header("User-Agent", "StrobeAndroid/1.0")
            .build()
        client.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) {
                throw IllegalStateException("HTTP ${resp.code} loading article")
            }
            val bytes = resp.body?.bytes() ?: throw IllegalStateException("Empty response")
            return TextDecoding.decodeMarkup(bytes)
        }
    }
}
