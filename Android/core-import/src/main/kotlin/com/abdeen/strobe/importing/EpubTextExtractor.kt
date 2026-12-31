package com.abdeen.strobe.importing

import com.abdeen.strobe.engine.BlockEnds
import com.abdeen.strobe.engine.Chapter
import com.abdeen.strobe.engine.TextCleaningLevel
import com.abdeen.strobe.engine.Tokenizer
import org.jsoup.Jsoup
import org.jsoup.nodes.Element
import org.jsoup.parser.Parser
import java.io.File
import java.net.URLDecoder

object EpubTextExtractor {
    private val ALLOWED_EXTS = setOf(
        "xml", "opf", "ncx", "html", "xhtml", "htm", "xht", "jpg", "jpeg", "png", "webp", "gif",
    )

    fun extract(file: File, cleaningLevel: TextCleaningLevel = TextCleaningLevel.STANDARD): ImportResult {
        val entries = try {
            ZipSafe.readAllEntries(file, ALLOWED_EXTS)
        } catch (e: Exception) {
            throw DocumentImportException.EpubExtractionFailed(e.message ?: "invalid archive")
        }

        // Parse container.xml to locate OPF
        val containerBytes = findEntry(entries, "META-INF/container.xml")
            ?: throw DocumentImportException.EpubExtractionFailed("Missing META-INF/container.xml")
        val containerDoc = Jsoup.parse(TextDecoding.decodeMarkup(containerBytes), "", Parser.xmlParser())
        val opfPath = containerDoc.selectFirst("rootfile")?.attr("full-path")?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?: throw DocumentImportException.EpubExtractionFailed("Missing OPF rootfile")
        val opfDir = if ('/' in opfPath) opfPath.substringBeforeLast('/') + "/" else ""
        val opfBytes = findEntry(entries, opfPath)
            ?: throw DocumentImportException.EpubExtractionFailed("Missing OPF: $opfPath")
        val opfDoc = Jsoup.parse(TextDecoding.decodeMarkup(opfBytes), "", Parser.xmlParser())

        val title = opfDoc.selectFirst("dc|title, title")?.text()?.trim()?.takeIf { it.isNotEmpty() }
        val creators = opfDoc.select("dc|creator, creator").map { it.text().trim() }.filter { it.isNotEmpty() }
        val author = AuthorNames.clean(creators)

        // Manifest map: id -> (resolvedPath, mediaType, properties)
        data class ManifestItem(val id: String, val path: String, val mediaType: String, val properties: String)
        val manifest = LinkedHashMap<String, ManifestItem>()
        for (el in opfDoc.select("manifest > item")) {
            val id = el.attr("id")
            val href = el.attr("href")
            if (id.isBlank() || href.isBlank()) continue
            val resolved = resolvePath(opfDir, href)
            manifest[id] = ManifestItem(id, resolved, el.attr("media-type"), el.attr("properties"))
        }

        val spinePaths = opfDoc.select("spine > itemref").mapNotNull { manifest[it.attr("idref")]?.path }
        if (spinePaths.isEmpty()) {
            throw DocumentImportException.EpubExtractionFailed("Empty spine")
        }

        // DRM check: META-INF/encryption.xml referencing any spine document
        findEntry(entries, "META-INF/encryption.xml")?.let { encBytes ->
            val encText = TextDecoding.decodeMarkup(encBytes)
            val spineSet = spinePaths.map { it.lowercase() }.toSet()
            val encDoc = Jsoup.parse(encText, "", Parser.xmlParser())
            for (ref in encDoc.select("CipherReference")) {
                val uri = ref.attr("URI").trim().lowercase()
                if (uri in spineSet || spineSet.any { it.endsWith(uri) }) {
                    throw DocumentImportException.EpubDrmProtected()
                }
            }
        }

        // Build TOC title lookup by file path (from EPUB3 nav or EPUB2 NCX)
        val tocTitles = HashMap<String, String>()
        val navItem = manifest.values.firstOrNull { it.properties.contains("nav") }
        if (navItem != null) {
            findEntry(entries, navItem.path)?.let { bytes ->
                val navDir = if ('/' in navItem.path) navItem.path.substringBeforeLast('/') + "/" else ""
                val navDoc = Jsoup.parse(TextDecoding.decodeMarkup(bytes))
                val tocNav = navDoc.selectFirst("nav[epub|type=toc], nav[role=doc-toc], nav")
                tocNav?.select("a[href]")?.forEach { a ->
                    val target = resolvePath(navDir, a.attr("href").substringBefore('#'))
                    val text = a.text().trim()
                    if (text.isNotEmpty()) tocTitles.putIfAbsent(target.lowercase(), text)
                }
            }
        }
        if (tocTitles.isEmpty()) {
            val ncxItem = manifest.values.firstOrNull { it.mediaType.contains("dtbncx") || it.path.endsWith(".ncx", true) }
            if (ncxItem != null) {
                findEntry(entries, ncxItem.path)?.let { bytes ->
                    val ncxDir = if ('/' in ncxItem.path) ncxItem.path.substringBeforeLast('/') + "/" else ""
                    val ncxDoc = Jsoup.parse(TextDecoding.decodeMarkup(bytes), "", Parser.xmlParser())
                    for (np in ncxDoc.select("navPoint")) {
                        val label = np.selectFirst("navLabel > text")?.text()?.trim() ?: continue
                        val src = np.selectFirst("content")?.attr("src")?.substringBefore('#') ?: continue
                        val target = resolvePath(ncxDir, src)
                        tocTitles.putIfAbsent(target.lowercase(), label)
                    }
                }
            }
        }

        // Walk spine documents
        val words = ArrayList<String>()
        val chapters = ArrayList<Chapter>()
        val blockEnds = BlockEnds.Builder()
        val carry = ArrayDeque<String>()

        for (path in spinePaths) {
            val bytes = findEntry(entries, path) ?: continue
            val doc = Jsoup.parse(TextDecoding.decodeMarkup(bytes))
            doc.select("script, style, noscript, nav, head").remove()
            if (cleaningLevel != TextCleaningLevel.NONE) {
                doc.select(".pg-header, .pg-footer, .pg-boilerplate, #pg-header, #pg-footer").forEach { el ->
                    if (el.text().contains("Gutenberg", ignoreCase = true)) el.remove()
                }
            }
            val body = doc.body() ?: continue
            val spineStartWord = words.size
            val tocTitle = tocTitles[path.lowercase()]
            val firstHeading = body.selectFirst("h1, h2")?.text()?.trim()?.takeIf { it.isNotEmpty() }

            if (tocTitle != null) {
                chapters.add(Chapter(tocTitle, spineStartWord))
            } else if (firstHeading != null) {
                chapters.add(Chapter(firstHeading, spineStartWord))
            }

            extractBlocksFromElement(body, words, blockEnds, carry, chapters, allowHeadingChapters = tocTitle == null)
            while (carry.isNotEmpty()) words.add(carry.removeFirst())
            if (words.size > spineStartWord) {
                blockEnds.mark(words.lastIndex, BlockEnds.Kind.BLOCK)
            }
        }

        // Cover extraction: cover-image property -> meta name=cover -> image named "cover"
        val coverBytes = findCoverBytes(opfDoc, manifest.values, entries)
        val coverJpeg = coverBytes?.let { CoverImage.encodeJpeg(it) }

        return ImportResult(
            words = words,
            complexityScores = FloatArray(0),
            chapters = chapters.filter { it.wordIndex in words.indices }
                .distinctBy { it.wordIndex to it.title.lowercase() },
            sourceType = DocumentSourceType.EPUB,
            title = title,
            blockEnds = blockEnds.build(),
            coverJpeg = coverJpeg,
            author = author,
        )
    }

    private fun extractBlocksFromElement(
        root: Element,
        words: MutableList<String>,
        blockEnds: BlockEnds.Builder,
        carry: ArrayDeque<String>,
        chapters: MutableList<Chapter>,
        allowHeadingChapters: Boolean,
    ) {
        val blockTags = setOf("p", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote", "pre", "dt", "dd", "td", "th", "figcaption")
        val elements = root.select(blockTags.joinToString(","))
        if (elements.isEmpty()) {
            val text = root.text().trim()
            if (text.isNotEmpty()) {
                Tokenizer.appendTokenizedText(text, words, carry, startsBlock = true)
            }
            return
        }
        for (el in elements) {
            // Skip outer containers that wrap nested block tags
            if (el.children().any { it.tagName().lowercase() in blockTags }) continue
            val text = el.text().trim()
            if (text.isEmpty()) continue
            val tag = el.tagName().lowercase()
            val startIdx = words.size
            if (allowHeadingChapters && tag in setOf("h1", "h2") && text.length <= 120) {
                if (chapters.none { it.wordIndex == startIdx }) {
                    chapters.add(Chapter(text, startIdx))
                }
            }
            Tokenizer.appendTokenizedText(text, words, carry, startsBlock = true)
            while (carry.isNotEmpty()) words.add(carry.removeFirst())
            if (words.size > startIdx) {
                val kind = if (tag == "td" || tag == "th") BlockEnds.Kind.CELL else BlockEnds.Kind.BLOCK
                blockEnds.mark(words.lastIndex, kind)
            }
        }
    }

    private fun <T> findCoverBytes(
        opfDoc: org.jsoup.nodes.Document,
        items: Collection<T>,
        entries: Map<String, ByteArray>,
    ): ByteArray? {
        @Suppress("UNCHECKED_CAST")
        val manifestEl = opfDoc.select("manifest > item")
        val opfRoot = opfDoc.selectFirst("manifest") ?: return null
        val byId = HashMap<String, String>()
        val byPropCover = ArrayList<String>()
        val byNameCover = ArrayList<String>()
        for (el in manifestEl) {
            val id = el.attr("id")
            val href = el.attr("href")
            val media = el.attr("media-type")
            if (id.isNotBlank()) byId[id] = href
            if (el.attr("properties").contains("cover-image") && media.startsWith("image/")) {
                byPropCover.add(href)
            }
            if (media.startsWith("image/") && href.contains("cover", ignoreCase = true)) {
                byNameCover.add(href)
            }
        }
        val metaCoverId = opfDoc.selectFirst("meta[name=cover]")?.attr("content")?.trim()
        val candidates = buildList {
            addAll(byPropCover)
            if (metaCoverId != null) {
                byId[metaCoverId]?.let { add(it) } ?: add(metaCoverId)
            }
            addAll(byNameCover)
        }
        for (href in candidates) {
            val match = entries.entries.firstOrNull { (k, _) ->
                k.equals(href, ignoreCase = true) || k.endsWith("/$href", ignoreCase = true) ||
                    k.endsWith(href, ignoreCase = true)
            }
            if (match != null) return match.value
        }
        return null
    }

    private fun findEntry(entries: Map<String, ByteArray>, path: String): ByteArray? {
        entries[path]?.let { return it }
        val lower = path.lowercase()
        return entries.entries.firstOrNull { it.key.lowercase() == lower }?.value
    }

    private fun resolvePath(baseDir: String, href: String): String {
        val decoded = runCatching { URLDecoder.decode(href, Charsets.UTF_8.name()) }.getOrDefault(href)
        val combined = if (decoded.startsWith('/')) decoded.drop(1) else "$baseDir$decoded"
        val parts = ArrayDeque<String>()
        for (seg in combined.split('/')) {
            when {
                seg.isEmpty() || seg == "." -> Unit
                seg == ".." -> if (parts.isNotEmpty()) parts.removeLast()
                else -> parts.addLast(seg)
            }
        }
        return parts.joinToString("/")
    }
}
