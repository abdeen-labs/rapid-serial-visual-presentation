import Foundation

/// The words, chapters, and title read from a web page.
nonisolated struct HTMLExtractionResult {
    let words: [String]
    let chapters: [Chapter]
    let title: String?
    var blockEnds: BlockEnds = .none
    /// Its author as one line (``AuthorNames``), from `<meta name="author">`.
    var author: String? = nil
}

/// Reads an HTML file (`.html`, `.htm`, `.xhtml`) or a Safari web archive
/// (`.webarchive`) as the text the page shows, through ``EPUBContent``.
///
/// A saved page carries the site around its text, so only the page's
/// `<main>`, or else its only `<article>`, is read when it has one. Within
/// that, scripts, styles, navigation, forms and their controls, asides,
/// footers, embedded frames and media, and drawings are left out.
///
/// Each paragraph, heading, list item, and table cell is a ``TextBlock``,
/// and every heading is a chapter. The title is the page's `<title>`, or
/// its first `<h1>` when the title only adds the site's name to it, or
/// else the page's only level-1 heading when it comes first.
nonisolated enum HTMLTextExtractor {

    /// The largest page read: beyond any real page, bounding memory. A web
    /// archive holds the page's pictures too, so it may be larger.
    static let maxBytes = 64 << 20
    static let maxWebArchiveBytes = 256 << 20

    /// What a web page's parse skips and where its blocks break.
    static let webPage = EPUBContent.Options(
        skippedTags: [
            "script", "style", "title", "template", "noscript", "nav", "form", "button", "select",
            "textarea", "svg", "iframe", "object", "video", "audio", "canvas", "aside", "footer", "dialog",
        ],
        blockTags: [
            "p", "div", "h1", "h2", "h3", "h4", "h5", "h6", "li", "blockquote", "section", "article",
            "main", "header", "body", "ul", "ol", "dl", "dt", "dd", "pre", "figure", "figcaption",
            "table", "caption", "thead", "tbody", "tfoot", "tr", "td", "th", "hr", "address",
            "details", "summary", "center", "fieldset", "legend",
        ],
        spaceTags: ["br"],
        readsTables: true
    )

    /// With `removingGutenbergBoilerplate`, Project Gutenberg's header and
    /// footer elements are left out (``GutenbergBoilerplate``).
    static func extractWordsAndChapters(
        from url: URL, isWebArchive: Bool, removingGutenbergBoilerplate: Bool = false
    ) throws -> HTMLExtractionResult {
        let limit = isWebArchive ? maxWebArchiveBytes : maxBytes
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= limit,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            throw DocumentImportError.noReadableText
        }
        let html = isWebArchive ? try webArchiveHTML(data) : decode(data)
        return try extract(html: html, removingGutenbergBoilerplate: removingGutenbergBoilerplate)
    }

    static func extract(html: String, removingGutenbergBoilerplate: Bool = false) throws -> HTMLExtractionResult {
        let pageTitle = title(in: html)
        let section = readableSection(of: html)
        try Task.checkCancellation()
        let content = EPUBContent.parse(
            Data(section.utf8), options: webPage, removingGutenbergBoilerplate: removingGutenbergBoilerplate
        )
        try Task.checkCancellation()
        let blocks = Self.blocks(of: content)
        let structured = try StructuredText.assemble(blocks)
        let firstHeading = blocks.first { $0.headingLevel == 1 }.map { StructuredText.collapsingWhitespace($0.text) }
        return HTMLExtractionResult(
            words: structured.words,
            chapters: structured.chapters,
            title: title(pageTitle: pageTitle, firstHeading: firstHeading) ?? structured.leadingTitle,
            blockEnds: structured.blockEnds,
            author: author(in: html)
        )
    }

    // MARK: - Title

    nonisolated private static let titlePattern = try! NSRegularExpression(
        pattern: #"<title\b[^>]*>([\s\S]*?)</title\s*>"#, options: [.caseInsensitive]
    )

    /// The page's `<title>`, as text: in its head, not a drawing's in its
    /// body.
    static func title(in html: String) -> String? {
        let source = html as NSString
        let all = NSRange(location: 0, length: source.length)
        let head = NSRange(location: 0, length: bodyPattern.firstMatch(in: html, range: all)?.range.location ?? source.length)
        guard let match = titlePattern.firstMatch(in: html, range: head) else {
            return nil
        }
        let title = StructuredText.collapsingWhitespace(
            EPUBTextExtractor.resolveHTMLEntities(source.substring(with: match.range(at: 1)))
        )
        return title.isEmpty ? nil : title
    }

    /// The page's title, or its first heading when the title is that
    /// heading plus the site's name (`Heading | Site`).
    static func title(pageTitle: String?, firstHeading: String?) -> String? {
        guard let pageTitle else { return nil }
        if let firstHeading, !firstHeading.isEmpty, firstHeading != pageTitle,
           pageTitle.localizedCaseInsensitiveContains(firstHeading) {
            return firstHeading
        }
        return pageTitle
    }

    // MARK: - Author

    nonisolated private static let metaPattern = try! NSRegularExpression(
        pattern: #"<meta\b[^>]*>"#, options: [.caseInsensitive]
    )
    nonisolated private static let metaAttributePattern = try! NSRegularExpression(
        pattern: #"([A-Za-z:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#
    )

    /// Who wrote the page, as one line (``AuthorNames/webByline(_:)``): the
    /// first `<meta name="author">` in its head.
    static func author(in html: String) -> String? {
        let source = html as NSString
        let all = NSRange(location: 0, length: source.length)
        let head = NSRange(location: 0, length: bodyPattern.firstMatch(in: html, range: all)?.range.location ?? source.length)
        for meta in metaPattern.matches(in: html, range: head) {
            var attributes: [String: String] = [:]
            metaAttributePattern.enumerateMatches(in: html, range: meta.range) { attribute, _, _ in
                guard let attribute else { return }
                let value = (2...4).map { attribute.range(at: $0) }.first { $0.location != NSNotFound }
                let key = source.substring(with: attribute.range(at: 1)).lowercased()
                if attributes[key] == nil { attributes[key] = value.map { source.substring(with: $0) } ?? "" }
            }
            guard attributes["name"]?.lowercased() == "author", let content = attributes["content"] else { continue }
            return AuthorNames.webByline(EPUBTextExtractor.resolveHTMLEntities(content))
        }
        return nil
    }

    // MARK: - The page's own text

    nonisolated private static let bodyPattern = try! NSRegularExpression(pattern: #"<body\b[^>]*>"#, options: [.caseInsensitive])
    nonisolated private static let mainOpenPattern = try! NSRegularExpression(pattern: #"<main\b[^>]*>"#, options: [.caseInsensitive])
    nonisolated private static let mainClosePattern = try! NSRegularExpression(pattern: #"</main\s*>"#, options: [.caseInsensitive])
    nonisolated private static let articleOpenPattern = try! NSRegularExpression(pattern: #"<article\b[^>]*>"#, options: [.caseInsensitive])
    nonisolated private static let articleClosePattern = try! NSRegularExpression(pattern: #"</article\s*>"#, options: [.caseInsensitive])

    /// The part of the page that is its own text: its `<main>`, or else its
    /// only `<article>`, or else its body (all of it when it has no
    /// `<body>` tag, as a fragment may not).
    static func readableSection(of html: String) -> String {
        let source = html as NSString
        let all = NSRange(location: 0, length: source.length)
        var start = 0
        if let body = bodyPattern.firstMatch(in: html, range: all) {
            start = NSMaxRange(body.range)
        }
        let rest = NSRange(location: start, length: source.length - start)

        func section(open: NSRegularExpression, close: NSRegularExpression, onlyOne: Bool) -> String? {
            let opens = open.matches(in: html, range: rest)
            guard let first = opens.first, !onlyOne || opens.count == 1,
                  let last = close.matches(in: html, range: rest).last,
                  last.range.location >= NSMaxRange(first.range) else { return nil }
            return source.substring(with: NSRange(
                location: NSMaxRange(first.range), length: last.range.location - NSMaxRange(first.range)
            ))
        }
        return section(open: mainOpenPattern, close: mainClosePattern, onlyOne: false)
            ?? section(open: articleOpenPattern, close: articleClosePattern, onlyOne: true)
            ?? source.substring(with: rest)
    }

    /// The parsed page's blocks: a block for each run of text between block
    /// breaks, a heading's level on the first with text from where the
    /// heading starts, and table cells marked as cells.
    static func blocks(of content: EPUBContent) -> [TextBlock] {
        let text = content.text as NSString
        let bounds = Set([0, text.length] + content.blockBreaks.filter { $0 <= text.length }).sorted()
        var headings = content.headings.sorted { $0.offset < $1.offset }[...]

        var segments: [(start: Int, end: Int, block: TextBlock)] = []
        for (start, end) in zip(bounds, bounds.dropFirst()) {
            let segment = StructuredText.collapsingWhitespace(text.substring(with: NSRange(location: start, length: end - start)))
            guard !segment.isEmpty else { continue }
            var level: Int?
            while let heading = headings.first, heading.offset < end {
                level = level ?? heading.level
                headings.removeFirst()
            }
            segments.append((start: start, end: end, block: TextBlock(segment, headingLevel: level)))
        }

        // Tables open and close between segments, never inside one.
        let tableEvents = (content.tableStarts.map { ($0, 1) } + content.tableEnds.map { ($0, -1) })
            .sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1 < $1.1 }
        var nextEvent = 0
        var tableDepth = 0
        var tableOpened = false
        var nextCellEnd = 0
        var blocks: [TextBlock] = []
        blocks.reserveCapacity(segments.count)
        for (index, segment) in segments.enumerated() {
            while nextEvent < tableEvents.count, tableEvents[nextEvent].0 <= segment.start {
                tableDepth = max(0, tableDepth + tableEvents[nextEvent].1)
                if tableEvents[nextEvent].1 > 0 { tableOpened = true }
                nextEvent += 1
            }
            var block = segment.block
            guard tableDepth > 0 else {
                tableOpened = false
                blocks.append(block)
                continue
            }
            // A segment ends a cell when a cell ends after it and before the
            // next segment's text.
            let nextStart = index + 1 < segments.count ? segments[index + 1].start : Int.max
            while nextCellEnd < content.cellEnds.count, content.cellEnds[nextCellEnd] < segment.end {
                nextCellEnd += 1
            }
            let endsCell = nextCellEnd < content.cellEnds.count && content.cellEnds[nextCellEnd] < nextStart
            block.headingLevel = nil
            if endsCell {
                block.isTableCell = true
                if tableOpened {
                    block.startsTable = true
                    tableOpened = false
                }
            } else {
                block.isInTable = true
            }
            blocks.append(block)
        }
        return blocks
    }

    // MARK: - Web archives

    /// The page a Safari web archive holds: its main resource, as HTML.
    static func webArchiveHTML(_ data: Data) throws -> String {
        guard let archive = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let main = archive["WebMainResource"] as? [String: Any],
              let resource = main["WebResourceData"] as? Data else {
            throw DocumentImportError.noReadableText
        }
        let type = (main["WebResourceMIMEType"] as? String)?.lowercased() ?? "text/html"
        let text = decode(resource, declaredEncoding: main["WebResourceTextEncodingName"] as? String)
        if type.contains("html") || type.contains("xml") { return text }
        guard type.hasPrefix("text/") else { throw DocumentImportError.noReadableText }
        // A text page: its paragraphs as HTML paragraphs.
        return PlainTextParagraphs.normalizingLineEnds(text)
            .components(separatedBy: "\n\n")
            .map { "<p>" + escaped($0) + "</p>" }
            .joined()
    }

    private static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }

    // MARK: - Decoding

    /// An HTML file's text, through ``TextDecoding``: a byte order mark,
    /// valid UTF-8, the charset the page declares, or a legacy encoding its
    /// text reads as. `declaredEncoding` is the one a web archive recorded
    /// for the page, which counts when the bytes aren't UTF-8 already.
    static func decode(_ data: Data, declaredEncoding: String? = nil) -> String {
        if let declaredEncoding, String(data: data, encoding: .utf8) == nil,
           let encoding = TextDecoding.encoding(forLabel: declaredEncoding),
           let text = String(data: data, encoding: encoding) {
            return text
        }
        return TextDecoding.decodeMarkup(data)
    }
}
