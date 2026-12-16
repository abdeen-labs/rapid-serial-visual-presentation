import Foundation

/// The result of extracting text from an EPUB file.
struct EPUBExtractionResult {
    let words: [String]
    let chapters: [Chapter]
    let title: String?
    /// Where blocks end: block elements and the end of each spine document.
    var blockEnds: BlockEnds = .none
    /// The book's cover as a ``CoverImage``, if it names one that reads.
    var coverImage: Data? = nil
    /// Its authors as one line (``AuthorNames``), if it names any.
    var author: String? = nil
}

/// Extracts tokenized words and chapter structure from EPUB files.
///
/// Supports both EPUB 2 (NCX table of contents) and EPUB 3 (nav document).
/// The extraction pipeline: unzip → parse OPF manifest → read spine-ordered
/// XHTML files → strip HTML → clean text → tokenize.
enum EPUBTextExtractor {

    /// Extracts words and chapters from an EPUB file.
    /// - Parameters:
    ///   - url: The file URL of the EPUB archive.
    ///   - cleaningLevel: How aggressively to remove boilerplate text.
    /// - Returns: Tokenized words, chapter list, and metadata title.
    /// - Throws: ``DocumentImportError/epubExtractionFailed`` if the archive is invalid.
    nonisolated static func extractWordsAndChapters(
        from url: URL,
        cleaningLevel: TextCleaningLevel = .standard
    ) throws -> EPUBExtractionResult {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("epub_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try ZIPExtractor.extract(zipAt: url, to: tempDir)

        let opfRelativePath = try findOPFPath(in: tempDir)
        let opfURL = tempDir.appendingPathComponent(opfRelativePath)
        let opfDir = opfURL.deletingLastPathComponent()

        let opf = try parseOPF(at: opfURL)

        try ensureSpineNotEncrypted(
            epubRoot: tempDir,
            opfRelativePath: opfRelativePath,
            opf: opf
        )

        // Phase 1: Collect raw text from spine-ordered XHTML files. Cleaning
        // also takes out Project Gutenberg's header and license.
        let removesGutenbergBoilerplate = cleaningLevel != .none
        var sectionTexts: [(path: String, content: EPUBContent)] = []
        sectionTexts.reserveCapacity(opf.spineItems.count)

        for (i, itemID) in opf.spineItems.enumerated() {
            // Keep a cancelled import (user tapped Cancel) responsive.
            if i % 16 == 0 { try Task.checkCancellation() }
            guard let href = opf.manifest[itemID] else { continue }
            let fileURL = opfDir.appendingPathComponent(href).standardizedFileURL

            autoreleasepool {
                guard let data = try? Data(contentsOf: fileURL) else { return }
                sectionTexts.append((path: fileURL.path, content: EPUBContent.parse(
                    data, removingGutenbergBoilerplate: removesGutenbergBoilerplate
                )))
            }
        }
        // Older Project Gutenberg books mark the book with START and END
        // lines instead of elements.
        if removesGutenbergBoilerplate,
           let book = GutenbergBoilerplate.bookBounds(in: sectionTexts.map({ $0.content.text })) {
            for i in sectionTexts.indices {
                let lower = i == book.start.section ? book.start.offset : 0
                let upper = i == book.end.section ? book.end.offset : Int.max
                let kept = (book.start.section...book.end.section).contains(i) ? lower..<max(lower, upper) : 0..<0
                sectionTexts[i].content.blank(outside: kept)
            }
        }

        // Phase 2: Clean text
        let cleanedTexts = TextCleaner.cleanPages(
            sectionTexts.map { $0.content.text },
            level: cleaningLevel, preserveOffsets: true
        )

        // Phase 3: Tokenize cleaned sections
        var words: [String] = []
        words.reserveCapacity(sectionTexts.count * 500)
        var spineWordOffsets: [String: Int] = [:]
        var anchorWordOffsets: [String: [String: Int]] = [:]
        var headingChapters: [Chapter] = []
        var blockEnds = BlockEnds()
        var carry: String?

        for (i, pair) in sectionTexts.enumerated() {
            if i % 16 == 0 { try Task.checkCancellation() }
            // Each spine document starts a block.
            if carry == nil, !words.isEmpty { blockEnds.mark(words.count - 1, as: .block) }
            let positions = pair.content.appendWords(
                cleanedText: cleanedTexts[i], into: &words, carry: &carry, blockEnds: &blockEnds
            )
            spineWordOffsets[pair.path] = positions[0]
            anchorWordOffsets[pair.path] = pair.content.anchors.compactMapValues { positions[$0] }
            headingChapters += pair.content.headings.compactMap { heading in
                positions[heading.offset].map { Chapter(title: heading.title, wordIndex: $0) }
            }
        }

        if let carry, !carry.isEmpty {
            words.append(carry)
        }
        if !words.isEmpty { blockEnds.mark(words.count - 1, as: .block) }

        // Extract chapters from NCX or NAV
        let chapters = extractChapters(
            opf: opf,
            opfDir: opfDir,
            spineWordOffsets: spineWordOffsets,
            anchorWordOffsets: anchorWordOffsets
        )
        // Explicit TOC labels take precedence over headings at the same word.
        let allChapters = deduplicateChapters(chapters + headingChapters)
            .filter { words.indices.contains($0.wordIndex) }

        try Task.checkCancellation()
        let cover = opf.coverHref.flatMap { href in
            autoreleasepool { coverImage(href: href, opfDir: opfDir, epubRoot: tempDir) }
        }

        return EPUBExtractionResult(
            words: words, chapters: allChapters, title: opf.title, blockEnds: blockEnds, coverImage: cover,
            author: opf.author
        )
    }

    // MARK: - Cover

    /// Cover pages are small; a larger one isn't read.
    nonisolated private static let maxCoverPageBytes = 4 << 20

    /// The cover `href` names (an image, or a page showing one) as a
    /// ``CoverImage``. Nil whenever it can't be read: a book imports without
    /// its cover rather than not at all.
    nonisolated private static func coverImage(href: String, opfDir: URL, epubRoot: URL) -> Data? {
        guard var url = archiveFile(href, relativeTo: opfDir, in: epubRoot) else { return nil }
        if ["xhtml", "html", "htm", "xml"].contains(url.pathExtension.lowercased()) {
            guard let page = readFile(url, maxBytes: maxCoverPageBytes),
                  let source = coverImageSource(inPage: page),
                  let imageURL = archiveFile(source, relativeTo: url.deletingLastPathComponent(), in: epubRoot)
            else { return nil }
            url = imageURL
        }
        guard let data = readFile(url, maxBytes: CoverImage.maxSourceBytes) else { return nil }
        return CoverImage.encode(imageData: data)
    }

    /// The image a cover page shows: its first `<img>`, or the first SVG
    /// `<image>`, as many EPUB 2 cover pages draw it. The path is relative
    /// to the page.
    nonisolated static func coverImageSource(inPage data: Data) -> String? {
        let parser = SimpleXMLParser()
        parser.parse(data: data)
        for element in parser.elements {
            let source: String? = switch element.name {
            case "img": element.attributes["src"]
            case "image": element.attributes["xlink:href"] ?? element.attributes["href"]
            default: nil
            }
            if let source = source.map({ pathPart($0) }), !source.isEmpty { return source }
        }
        return nil
    }

    /// The cover the package file names, relative to it; see
    /// ``coverHref(in:)``.
    nonisolated static func coverHref(inOPF data: Data) -> String? {
        let parser = SimpleXMLParser()
        parser.parse(data: data)
        return coverHref(in: parser.elements)
    }

    /// The cover in a package file's elements, by the first rule that finds
    /// one: the EPUB 3 manifest item marked `cover-image`; the item EPUB 2's
    /// `<meta name="cover">` names (by ID, or by path as some books write
    /// it); the guide's cover page; or else an image item called "cover".
    nonisolated private static func coverHref(in elements: [SimpleXMLParser.Element]) -> String? {
        var items: [(id: String, href: String, mediaType: String)] = []
        var coverImageItem: String?
        var coverMeta: String?
        var guideCover: String?

        for element in elements {
            switch element.name {
            case "item":
                guard let id = element.attributes["id"], let href = element.attributes["href"] else { continue }
                let decodedHref = href.removingPercentEncoding ?? href
                items.append((id, decodedHref, element.attributes["media-type"]?.lowercased() ?? ""))
                if coverImageItem == nil,
                   let properties = element.attributes["properties"],
                   properties.split(whereSeparator: \.isWhitespace).contains("cover-image") {
                    coverImageItem = decodedHref
                }
            case "meta":
                if coverMeta == nil, element.attributes["name"]?.lowercased() == "cover",
                   let content = element.attributes["content"], !content.isEmpty {
                    coverMeta = content
                }
            case "reference":
                if guideCover == nil, element.attributes["type"]?.lowercased() == "cover",
                   let href = element.attributes["href"] {
                    let path = pathPart(href)
                    if !path.isEmpty { guideCover = path }
                }
            default:
                break
            }
        }

        if let coverImageItem { return coverImageItem }
        if let coverMeta {
            if let item = items.first(where: { $0.id == coverMeta }) { return item.href }
            let path = coverMeta.removingPercentEncoding ?? coverMeta
            if let item = items.first(where: { $0.href == path }) { return item.href }
        }
        if let guideCover { return guideCover }
        return items.first { item in
            item.mediaType.hasPrefix("image/")
                && (item.id.lowercased().contains("cover")
                    || (item.href as NSString).lastPathComponent.lowercased().contains("cover"))
        }?.href
    }

    /// A link's path: without its fragment or query, percent-decoded.
    nonisolated private static func pathPart(_ link: String) -> String {
        let end = link.firstIndex(where: { $0 == "#" || $0 == "?" }) ?? link.endIndex
        let path = String(link[..<end])
        return path.removingPercentEncoding ?? path
    }

    /// The file `path` names relative to `base`, if it's inside the
    /// unzipped book.
    nonisolated private static func archiveFile(_ path: String, relativeTo base: URL, in epubRoot: URL) -> URL? {
        guard !path.isEmpty else { return nil }
        let url = base.appendingPathComponent(path).standardizedFileURL
        let rootPath = epubRoot.standardizedFileURL.path
        guard url.path.hasPrefix(rootPath.hasSuffix("/") ? rootPath : rootPath + "/") else { return nil }
        return url
    }

    /// A file's contents, unless it's missing or larger than `maxBytes`.
    nonisolated private static func readFile(_ url: URL, maxBytes: Int) -> Data? {
        guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
              size > 0, size <= maxBytes else { return nil }
        return try? Data(contentsOf: url)
    }

    // MARK: - DRM detection

    /// Throws ``DocumentImportError/epubDRMProtected`` if any spine content
    /// document is listed in `META-INF/encryption.xml`.
    ///
    /// `encryption.xml` alone doesn't imply DRM — its common benign use is
    /// font obfuscation, which leaves content documents unencrypted. Only
    /// encrypted *spine* entries make the book unreadable; without this check
    /// they would decode as binary garbage and import as mojibake "words".
    nonisolated private static func ensureSpineNotEncrypted(
        epubRoot: URL,
        opfRelativePath: String,
        opf: OPFResult
    ) throws {
        let encryptionURL = epubRoot
            .appendingPathComponent("META-INF", isDirectory: true)
            .appendingPathComponent("encryption.xml")
        guard let data = try? Data(contentsOf: encryptionURL) else { return }

        let parser = SimpleXMLParser()
        parser.parse(data: data)

        // <enc:CipherReference URI="..."/> paths are relative to the archive root.
        var encryptedPaths = Set<String>()
        for element in parser.elements where element.name == "CipherReference" {
            if let uri = element.attributes["URI"] {
                let decoded = uri.removingPercentEncoding ?? uri
                encryptedPaths.insert(normalizedArchivePath(decoded))
            }
        }
        guard !encryptedPaths.isEmpty else { return }

        // Spine hrefs are relative to the OPF's directory — translate to
        // archive-root-relative paths before comparing.
        let opfDirPrefix: String
        if let lastSlash = opfRelativePath.lastIndex(of: "/") {
            opfDirPrefix = String(opfRelativePath[...lastSlash])
        } else {
            opfDirPrefix = ""
        }

        for itemID in opf.spineItems {
            guard let href = opf.manifest[itemID] else { continue }
            let rootRelative = normalizedArchivePath(opfDirPrefix + href)
            if encryptedPaths.contains(rootRelative) {
                throw DocumentImportError.epubDRMProtected
            }
        }
    }

    /// Resolves `.` / `..` segments and leading slashes so paths from
    /// encryption.xml and the OPF manifest compare consistently.
    nonisolated private static func normalizedArchivePath(_ path: String) -> String {
        let standardized = URL(fileURLWithPath: "/" + path).standardized.path
        return String(standardized.dropFirst())
    }

    // MARK: - container.xml → OPF path

    /// Reads `META-INF/container.xml` to find the path to the OPF package file.
    nonisolated private static func findOPFPath(in epubDir: URL) throws -> String {
        let containerURL = epubDir
            .appendingPathComponent("META-INF", isDirectory: true)
            .appendingPathComponent("container.xml")
        // A missing container.xml is a malformed EPUB — map to the import
        // error instead of surfacing a raw CocoaError with a temp-dir path.
        guard let data = try? Data(contentsOf: containerURL) else {
            throw DocumentImportError.epubExtractionFailed
        }
        let parser = SimpleXMLParser()
        parser.parse(data: data)

        // Look for <rootfile full-path="..."/>
        for element in parser.elements where element.name == "rootfile" {
            if let fullPath = element.attributes["full-path"], !fullPath.isEmpty {
                return fullPath
            }
        }
        throw DocumentImportError.epubExtractionFailed
    }

    // MARK: - OPF parsing

    /// Parsed contents of the OPF (Open Packaging Format) manifest file.
    private struct OPFResult {
        let manifest: [String: String]   // id → href
        let spineItems: [String]          // ordered item IDs
        let tocID: String?                // NCX manifest ID
        let navHref: String?              // EPUB3 nav document href
        let title: String?                // <dc:title>
        let coverHref: String?            // see `coverHref(in:)`
        let author: String?               // see `author(in:)`
    }

    /// Parses the OPF package file to extract manifest items, reading order, and metadata.
    nonisolated private static func parseOPF(at url: URL) throws -> OPFResult {
        guard let data = try? Data(contentsOf: url) else {
            throw DocumentImportError.epubExtractionFailed
        }
        let parser = SimpleXMLParser()
        parser.parse(data: data)

        var manifest: [String: String] = [:]
        var spineItems: [String] = []
        var tocID: String?
        var navHref: String?
        var title: String?

        for element in parser.elements {
            switch element.name {
            case "title":
                // <dc:title> — take the first non-empty one
                if title == nil,
                   let text = element.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !text.isEmpty {
                    title = text
                }
            case "item":
                if let id = element.attributes["id"],
                   let href = element.attributes["href"] {
                    let decodedHref = href.removingPercentEncoding ?? href
                    manifest[id] = decodedHref
                    // EPUB3 nav detection
                    if let properties = element.attributes["properties"],
                       properties.contains("nav") {
                        navHref = decodedHref
                    }
                }
            case "itemref":
                if let idref = element.attributes["idref"] {
                    spineItems.append(idref)
                }
            case "spine":
                tocID = element.attributes["toc"]
            default:
                break
            }
        }

        return OPFResult(
            manifest: manifest,
            spineItems: spineItems,
            tocID: tocID,
            navHref: navHref,
            title: title,
            coverHref: coverHref(in: parser.elements),
            author: author(in: parser.elements)
        )
    }

    // MARK: - Authors

    /// A `<dc:creator>` with what its attributes and refinements say.
    private struct Creator {
        var name: String
        var id: String?
        var roles: Set<String> = []
        var fileAs: String?
        var displaySeq: Int?
    }

    /// The authors the package file names, as one line; see `author(in:)`.
    nonisolated static func author(inOPF data: Data) -> String? {
        let parser = SimpleXMLParser()
        parser.parse(data: data)
        return author(in: parser.elements)
    }

    /// The book's authors from its `<dc:creator>` elements, as one line
    /// (``AuthorNames/byline(_:)``).
    ///
    /// A creator's role comes from EPUB 2's `opf:role` or EPUB 3's `<meta
    /// refines="#id" property="role">`, as a MARC relator code. When any
    /// creator is marked an author (`aut`), only those count; otherwise
    /// those without a role do, since a translator, illustrator, or editor
    /// is marked as one. EPUB 3's `display-seq` orders them, and a name in
    /// its sort form ("Austen, Jane") is turned around when `file-as` marks
    /// it as one, or when it's given only as `file-as`.
    nonisolated private static func author(in elements: [SimpleXMLParser.Element]) -> String? {
        // Prefixed as the file writes it: `opf:role`, `opf:file-as`.
        func attribute(_ name: String, of element: SimpleXMLParser.Element) -> String? {
            element.attributes.first { $0.key == name || $0.key.hasSuffix(":" + name) }?
                .value.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        var creators: [Creator] = []
        var refinements: [(id: String, property: String, value: String)] = []
        for element in elements {
            switch element.name {
            case "creator":
                var creator = Creator(
                    name: element.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                    id: element.attributes["id"],
                    fileAs: attribute("file-as", of: element).flatMap { $0.isEmpty ? nil : $0 }
                )
                if let role = attribute("role", of: element), !role.isEmpty {
                    creator.roles.insert(role.lowercased())
                }
                creators.append(creator)
            case "meta":
                guard let refines = element.attributes["refines"], refines.hasPrefix("#"),
                      let property = element.attributes["property"]?.lowercased(),
                      let value = element.text?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !value.isEmpty else { continue }
                refinements.append((String(refines.dropFirst()), property, value))
            default:
                break
            }
        }
        for refinement in refinements {
            guard let index = creators.firstIndex(where: { $0.id == refinement.id }) else { continue }
            switch refinement.property {
            case "role": creators[index].roles.insert(refinement.value.lowercased())
            case "file-as": creators[index].fileAs = creators[index].fileAs ?? refinement.value
            case "display-seq": creators[index].displaySeq = Int(refinement.value)
            default: break
            }
        }

        let authorRoles: Set<String> = ["aut", "author"]
        let marked = creators.filter { !$0.roles.isDisjoint(with: authorRoles) }
        let chosen = marked.isEmpty ? creators.filter(\.roles.isEmpty) : marked
        // Stable: creators without a place keep their order, after the rest.
        let ordered = chosen.enumerated().sorted { lhs, rhs in
            (lhs.element.displaySeq ?? Int.max, lhs.offset) < (rhs.element.displaySeq ?? Int.max, rhs.offset)
        }.map(\.element)
        let names = ordered.flatMap { creator -> [String] in
            let name = creator.name.isEmpty ? (creator.fileAs ?? "") : creator.name
            return AuthorNames.split(name).map { AuthorNames.readingOrder($0, fileAs: creator.fileAs) }
        }
        return AuthorNames.byline(names)
    }

    // MARK: - Chapter extraction

    /// Extracts chapters by trying EPUB 3 nav document first, then falling back to EPUB 2 NCX.
    nonisolated private static func extractChapters(
        opf: OPFResult,
        opfDir: URL,
        spineWordOffsets: [String: Int],
        anchorWordOffsets: [String: [String: Int]]
    ) -> [Chapter] {
        // Try EPUB3 nav first, then NCX
        if let navHref = opf.navHref {
            let navURL = opfDir.appendingPathComponent(navHref)
            if let chapters = parseNavDocument(
                at: navURL,
                spineWordOffsets: spineWordOffsets, anchorWordOffsets: anchorWordOffsets
            ), !chapters.isEmpty {
                return chapters
            }
        }

        if let tocID = opf.tocID,
           let tocHref = opf.manifest[tocID] {
            let ncxURL = opfDir.appendingPathComponent(tocHref)
            if let chapters = parseNCX(
                at: ncxURL,
                spineWordOffsets: spineWordOffsets, anchorWordOffsets: anchorWordOffsets
            ), !chapters.isEmpty {
                return chapters
            }
        }

        return []
    }

    // MARK: - EPUB3 Nav parsing

    /// Parses an EPUB 3 navigation document (`<nav>`) for chapter titles and hrefs.
    nonisolated private static func parseNavDocument(
        at url: URL,
        spineWordOffsets: [String: Int],
        anchorWordOffsets: [String: [String: Int]]
    ) -> [Chapter]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let parser = SimpleXMLParser()
        parser.parse(data: data)

        var chapters: [Chapter] = []

        // Nav documents use <a href="...">Title</a> inside <li> elements
        for element in parser.elements where element.name == "a" && element.isInTOC {
            guard let href = element.attributes["href"],
                  let rawTitle = element.text else { continue }
            let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }

            if let wordIndex = resolveWordIndex(
                href: href, referenceURL: url,
                spineWordOffsets: spineWordOffsets, anchorWordOffsets: anchorWordOffsets
            ) {
                chapters.append(Chapter(title: title, wordIndex: wordIndex))
            }
        }

        return deduplicateChapters(chapters)
    }

    // MARK: - NCX parsing

    /// Parses an EPUB 2 NCX file for chapter titles and content sources.
    nonisolated private static func parseNCX(
        at url: URL,
        spineWordOffsets: [String: Int],
        anchorWordOffsets: [String: [String: Int]]
    ) -> [Chapter]? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let parser = NCXParser()
        parser.parse(data: data)

        var chapters: [Chapter] = []

        // All nested navPoints, in document order
        for navPoint in parser.navPoints {
            guard let title = navPoint.title, !title.isEmpty,
                  let src = navPoint.src else { continue }

            if let wordIndex = resolveWordIndex(
                href: src, referenceURL: url,
                spineWordOffsets: spineWordOffsets, anchorWordOffsets: anchorWordOffsets
            ) {
                chapters.append(Chapter(title: title, wordIndex: wordIndex))
            }
        }

        return deduplicateChapters(chapters)
    }

    // MARK: - Href resolution

    /// Resolve relative paths and fragment identifiers separately, decoding
    /// exactly once so escaped filenames and case-sensitive IDs stay intact.
    nonisolated private static func resolveWordIndex(
        href: String,
        referenceURL: URL,
        spineWordOffsets: [String: Int],
        anchorWordOffsets: [String: [String: Int]]
    ) -> Int? {
        guard let resolved = URL(string: href, relativeTo: referenceURL)?.absoluteURL,
              resolved.isFileURL else { return nil }
        let path = resolved.standardizedFileURL.path
        if let fragment = resolved.fragment, !fragment.isEmpty {
            let id = fragment.removingPercentEncoding ?? fragment
            // A missing fragment must not silently point at the file's start.
            return anchorWordOffsets[path]?[id]
        }
        return spineWordOffsets[path]
    }

    /// Keep the first label for each unique position, then put it in reading order.
    nonisolated private static func deduplicateChapters(_ chapters: [Chapter]) -> [Chapter] {
        var seen = Set<Int>()
        return chapters.filter { seen.insert($0.wordIndex).inserted }
            .sorted { $0.wordIndex < $1.wordIndex }
    }

    // MARK: - HTML entity resolution

    /// Named entity bodies (the text between `&` and `;`) and their replacements.
    nonisolated private static let htmlEntityMap: [String: String] = [
        "nbsp": " ",
        "amp": "&",
        "lt": "<",
        "gt": ">",
        "quot": "\"",
        "apos": "'",
        "mdash": "\u{2014}",
        "ndash": "\u{2013}",
        "hellip": "\u{2026}",
        "lsquo": "\u{2018}",
        "rsquo": "\u{2019}",
        "ldquo": "\u{201C}",
        "rdquo": "\u{201D}",
        "trade": "\u{2122}",
        "reg": "\u{00AE}",
        "copy": "\u{00A9}",
        "bull": "\u{2022}",
        "deg": "\u{00B0}",
        "times": "\u{00D7}",
        "divide": "\u{00F7}",
        "laquo": "\u{00AB}",
        "raquo": "\u{00BB}",
        "frac12": "\u{00BD}",
        "frac14": "\u{00BC}",
        "frac34": "\u{00BE}",
    ]

    /// Longest entity body worth scanning for: `&#x10FFFF;` (8) with slack.
    nonisolated private static let maxEntityBodyLength = 16

    /// Resolves named and numeric (`&#NNN;` / `&#xHHH;`) HTML entities in a
    /// single left-to-right pass.
    ///
    /// A single pass makes double-encoded input decode correctly and
    /// deterministically: each resolved entity is emitted as plain text and
    /// never rescanned, so `&amp;lt;` → `&lt;` and `&amp;#65;` → `&#65;`
    /// (the multi-pass predecessor decoded those a second time, and its
    /// dictionary-ordered named pass made the result order-dependent).
    nonisolated static func resolveHTMLEntities(_ text: String) -> String {
        guard text.utf8.contains(0x26) else { return text }
        return resolveHTMLEntities(text[...])
    }

    /// Substring overload that scans UTF-8 bytes directly for `&` and `;`,
    /// appending literal spans verbatim in bulk.
    nonisolated static func resolveHTMLEntities(_ text: Substring) -> String {
        let utf8 = text.utf8
        let end = utf8.endIndex
        guard var amp = utf8.firstIndex(of: 0x26) else { return String(text) }

        var result = ""
        result.reserveCapacity(utf8.count)
        var literalStart = utf8.startIndex

        while true {
            // Find the terminating ';' within a bounded window.
            let bodyStart = utf8.index(after: amp)
            var j = bodyStart
            var semicolon: String.Index?
            var steps = 0
            while j < end, steps < maxEntityBodyLength {
                let b = utf8[j]
                if b == 0x3B { semicolon = j; break } // ';'
                if b == 0x26 { break } // '&' can't be inside an entity
                utf8.formIndex(after: &j)
                steps += 1
            }

            let nextSearch: String.Index
            if let semicolon,
               let replacement = entityReplacement(text[bodyStart..<semicolon]) {
                if literalStart < amp {
                    result.append(contentsOf: text[literalStart..<amp])
                }
                result.append(replacement)
                nextSearch = utf8.index(after: semicolon)
                literalStart = nextSearch
            } else {
                // Not a valid entity — keep '&' inside the pending literal span.
                nextSearch = bodyStart
            }

            guard nextSearch < end, let nextAmp = utf8[nextSearch..<end].firstIndex(of: 0x26) else {
                break
            }
            amp = nextAmp
        }

        if literalStart < end {
            result.append(contentsOf: text[literalStart..<end])
        }
        return result
    }

    /// Replacement for an entity body (`amp`, `#65`, `#x41`, …), or nil if invalid.
    nonisolated private static func entityReplacement(_ body: Substring) -> String? {
        let utf8 = body.utf8
        guard let first = utf8.first else { return nil }
        if first == 0x23 { // '#'
            let afterHash = utf8.index(after: utf8.startIndex)
            guard afterHash < utf8.endIndex else { return nil }
            let second = utf8[afterHash]
            if second == 0x78 || second == 0x58 { // 'x' or 'X'
                guard let codePoint = UInt32(body[utf8.index(after: afterHash)...], radix: 16),
                      let scalar = Unicode.Scalar(codePoint) else { return nil }
                return String(Character(scalar))
            }
            guard let codePoint = UInt32(body[afterHash...]),
                  let scalar = Unicode.Scalar(codePoint) else { return nil }
            return String(Character(scalar))
        }
        return htmlEntityMap[String(body)]
    }
}

// MARK: - Simple XML Parser (flat element collection)

/// Lightweight XML parser that collects all elements into a flat array.
/// Used for parsing container.xml, OPF manifests, and EPUB 3 nav documents.
///
/// Character data is attributed to every currently-open element, so an
/// element's `text` includes its descendants' text — nav-document titles
/// wrapped in child elements (`<a><span>Chapter 1</span></a>`) resolve to
/// the `<a>` element instead of being dropped.
///
/// `@unchecked Sendable` is safe here: instances are created, used, and discarded
/// within a single synchronous scope and are never shared across threads.
private final class SimpleXMLParser: NSObject, XMLParserDelegate, @unchecked Sendable {
    struct Element {
        let name: String
        let attributes: [String: String]
        var text: String?
        var isInTOC: Bool = false
    }

    /// Text is attributed to at most this many enclosing ancestors. Real
    /// package/nav documents nest titles a handful of levels deep; without a
    /// cap, a crafted document with thousands of open elements makes every
    /// character-data callback O(depth) and stores O(depth × text) copies —
    /// a memory-amplification DoS on import.
    nonisolated private static let maxAttributedAncestors = 32
    /// Cumulative cap on attributed text across the whole document. The
    /// documents this parser reads (container.xml, OPF, nav) are metadata —
    /// a few hundred KB of titles is far beyond any legitimate book.
    nonisolated private static let maxTotalAttributedBytes = 8 << 20

    nonisolated(unsafe) private(set) var elements: [Element] = []
    nonisolated(unsafe) private var openElementIndices: [Int] = []
    nonisolated(unsafe) private var totalAttributedBytes = 0

    nonisolated override init() { super.init() }

    nonisolated func parse(data: Data) {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = false
        parser.parse()
    }

    nonisolated func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String]
    ) {
        let localName = elementName.components(separatedBy: ":").last ?? elementName
        let parentIsTOC = openElementIndices.last.map { elements[$0].isInTOC } ?? false
        let types = (attributes["epub:type"] ?? "").split(whereSeparator: \.isWhitespace)
        let isTOC = localName == "nav" && (types.contains("toc") || attributes["role"] == "doc-toc")
        elements.append(Element(name: localName, attributes: attributes, isInTOC: parentIsTOC || isTOC))
        openElementIndices.append(elements.count - 1)
    }

    nonisolated func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard totalAttributedBytes < Self.maxTotalAttributedBytes else { return }
        let ancestors = openElementIndices.suffix(Self.maxAttributedAncestors)
        totalAttributedBytes += string.utf8.count * ancestors.count
        for index in ancestors {
            // In-place append: `(text ?? "") + string` copies each long-lived
            // ancestor's entire accumulated text on every callback, which is
            // quadratic for large nav/TOC documents.
            if elements[index].text == nil {
                elements[index].text = string
            } else {
                elements[index].text?.append(string)
            }
        }
    }

    nonisolated func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?
    ) {
        if !openElementIndices.isEmpty {
            openElementIndices.removeLast()
        }
    }
}

// MARK: - NCX Parser (navPoint extraction)

/// Reads navPoints at every depth without mixing parent and child labels.
/// Instances are confined to a single synchronous parse.
private final class NCXParser: NSObject, XMLParserDelegate, @unchecked Sendable {
    struct NavPoint {
        var title: String?
        var src: String?
    }

    nonisolated(unsafe) private(set) var navPoints: [NavPoint] = []
    nonisolated(unsafe) private var stack: [Int] = []
    nonisolated(unsafe) private var inText = false

    nonisolated override init() { super.init() }

    nonisolated func parse(data: Data) {
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.parse()
    }

    nonisolated func parser(
        _ parser: XMLParser, didStartElement elementName: String,
        namespaceURI: String?, qualifiedName: String?, attributes: [String: String]
    ) {
        let name = elementName.components(separatedBy: ":").last ?? elementName
        switch name {
        case "navPoint":
            navPoints.append(NavPoint(title: nil, src: nil))
            stack.append(navPoints.count - 1)
        case "text":
            inText = !stack.isEmpty
        case "content":
            if let index = stack.last { navPoints[index].src = attributes["src"] }
        default: break
        }
    }

    nonisolated func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inText, let index = stack.last {
            if navPoints[index].title == nil { navPoints[index].title = "" }
            navPoints[index].title?.append(string)
        }
    }

    nonisolated func parser(
        _ parser: XMLParser, didEndElement elementName: String,
        namespaceURI: String?, qualifiedName: String?
    ) {
        let name = elementName.components(separatedBy: ":").last ?? elementName
        if name == "text" { inText = false }
        if name == "navPoint", let index = stack.popLast() {
            navPoints[index].title = navPoints[index].title?.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
