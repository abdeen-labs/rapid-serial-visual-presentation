import Foundation

/// The words, chapters, and title read from a Word document.
nonisolated struct DOCXExtractionResult {
    let words: [String]
    let chapters: [Chapter]
    let title: String?
    var blockEnds: BlockEnds = .none
    /// Its author as one line (``AuthorNames``), from its core properties.
    var author: String? = nil
}

/// Reads a Word document (`.docx`, Office Open XML) as the text it shows.
///
/// The document is a ZIP of XML parts, unzipped by ``ZIPExtractor``. Its
/// main part, styles, numbering, and notes are found through the package's
/// relationships, so documents from Word, Pages, Google Docs, and
/// LibreOffice all read, in both the transitional and the strict schema.
///
/// What's read, as ``TextBlock``s:
/// - Each paragraph is a block, and each table cell's last paragraph ends a
///   cell. A paragraph is a heading when its outline level says so, set on
///   the paragraph or on its style (which every heading style has, whatever
///   its name or language), or when its style is named `heading 1` to
///   `heading 9`; every heading is a chapter. A paragraph in the `Title`
///   style is a level-1 heading.
/// - Numbered lists keep their numbers as Word draws them (`3.`, `b)`,
///   `1.2.`); bullets aren't read.
/// - Tracked changes read as accepted: inserted text is read, deleted text
///   and moved-away text never are. A deleted paragraph mark joins its
///   paragraph to the next.
/// - Fields read as their results (a cross-reference, a date, a link's
///   text), never their codes; a table of contents or an index isn't read.
/// - A text box reads after the paragraph it's anchored in, once: of
///   alternate content, only the first choice is read.
/// - Footnote and endnote references drop out of the sentence, and the
///   notes read at the end, footnotes first, in the order they're cited.
/// - Tabs and line and page breaks read as spaces, nonbreaking and optional
///   hyphens as the tokenizer expects them, and Symbol font characters as
///   the characters they draw.
///
/// What isn't read: hidden text, comments, headers and footers, content
/// control placeholders, pictures' descriptions, and other parts such as
/// charts.
///
/// The title is the document's own (`docProps/core.xml`), or the first
/// paragraph in the `Title` style, or else its only level-1 heading when it
/// comes first.
nonisolated enum DOCXTextExtractor {

    static func extractWordsAndChapters(from url: URL) throws -> DOCXExtractionResult {
        try checkIsPackage(url)

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("docx_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        do {
            try ZIPExtractor.extract(zipAt: url, to: root)
        } catch {
            throw DocumentImportError.wordExtractionFailed
        }
        try Task.checkCancellation()

        let package = DOCXPackage(root: root)
        guard let documentPath = package.mainDocumentPath,
              let document = package.read(documentPath) else {
            throw DocumentImportError.wordExtractionFailed
        }
        let related = package.relatedParts(of: documentPath)
        let content = try read(DOCXParts(
            document: document,
            styles: related.styles.flatMap(package.read),
            numbering: related.numbering.flatMap(package.read),
            footnotes: related.footnotes.flatMap(package.read),
            endnotes: related.endnotes.flatMap(package.read)
        ))
        let structured = try StructuredText.assemble(content.blocks)
        return DOCXExtractionResult(
            words: structured.words,
            chapters: structured.chapters,
            title: package.coreTitle ?? content.titleStyleText ?? structured.leadingTitle,
            blockEnds: structured.blockEnds,
            author: package.coreAuthor
        )
    }

    // MARK: - Reading parts

    /// The XML of the parts a document's text comes from.
    nonisolated struct DOCXParts {
        var document: Data
        var styles: Data?
        var numbering: Data?
        var footnotes: Data?
        var endnotes: Data?

        init(document: Data, styles: Data? = nil, numbering: Data? = nil, footnotes: Data? = nil, endnotes: Data? = nil) {
            self.document = document
            self.styles = styles
            self.numbering = numbering
            self.footnotes = footnotes
            self.endnotes = endnotes
        }
    }

    /// The blocks the parts read as, the cited notes last, and the text of
    /// the first paragraph in the `Title` style.
    static func read(_ parts: DOCXParts) throws -> (blocks: [TextBlock], titleStyleText: String?) {
        let styles = parts.styles.map(DOCXStyles.parse) ?? DOCXStyles()
        try Task.checkCancellation()
        let numbering = parts.numbering.map(DOCXNumbering.parse) ?? DOCXNumbering()
        try Task.checkCancellation()

        let body = try DOCXPartReader.read(parts.document, mode: .body, styles: styles, numbering: numbering)
        var blocks = body.blocks
        for (isEndnote, data) in [(false, parts.footnotes), (true, parts.endnotes)] {
            guard let data else { continue }
            let notes = try DOCXPartReader.read(data, mode: .notes, styles: styles, numbering: numbering).notes
            var seen = Set<String>()
            for reference in body.noteReferences where reference.isEndnote == isEndnote {
                guard seen.insert(reference.id).inserted else { continue }
                blocks += notes[reference.id] ?? []
            }
        }
        return (blocks, body.titleStyleText)
    }

    // MARK: - Protected and older files

    /// Throws unless the file is a ZIP package. A password-protected Word
    /// document, and an older binary one (`.doc`), is an OLE compound file
    /// instead; the first holds an `EncryptedPackage` stream and the second
    /// a `WordDocument` one.
    static func checkIsPackage(_ url: URL) throws {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            throw DocumentImportError.wordExtractionFailed
        }
        let header = (try? handle.read(upToCount: 8)) ?? Data()
        try? handle.close()
        if header.starts(with: [0x50, 0x4B]) { return }
        guard header.starts(with: [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe) else {
            throw DocumentImportError.wordExtractionFailed
        }
        func streamName(_ name: String) -> Data {
            Data(name.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        }
        if data.range(of: streamName("EncryptedPackage")) != nil {
            throw DocumentImportError.wordPasswordProtected
        }
        if data.range(of: streamName("WordDocument")) != nil {
            throw DocumentImportError.wordLegacyFormat
        }
        throw DocumentImportError.wordExtractionFailed
    }
}

// MARK: - Package

/// An unzipped Office Open XML package and the relationships that say
/// which part is which.
nonisolated struct DOCXPackage {
    let root: URL

    /// The most a part read here may hold.
    private static let maxPartBytes = 100 << 20

    /// The main document part, by the package's relationship to it, or
    /// where Word puts it.
    var mainDocumentPath: String? {
        let target = relationships(of: "")
            .first { $0.type.hasSuffix("/officeDocument") }?.target ?? "word/document.xml"
        return Self.resolve(target, relativeTo: "")
    }

    /// The document's own title, from its core properties.
    var coreTitle: String? { coreProperty("title") }

    /// Who wrote the document, as one line (``AuthorNames``): its core
    /// properties' creator, which Word fills in with the account's name, so
    /// one that reads as a username or the software is dropped.
    var coreAuthor: String? { coreProperty("creator").flatMap { AuthorNames.byline([$0]) } }

    /// The text of the first `name` element in the core properties
    /// (`dc:title`, `dc:creator`), or nil when it's missing or blank.
    private func coreProperty(_ name: String) -> String? {
        let path = relationships(of: "").first { $0.type.hasSuffix("/core-properties") }
            .flatMap { Self.resolve($0.target, relativeTo: "") } ?? "docProps/core.xml"
        guard let data = read(path) else { return nil }
        var value = ""
        var isInside = false
        var found = false
        try? OOXMLEventParser.parse(data, start: { element, _, _ in
            if !found, element.name == name { isInside = true }
            return false
        }, end: { element, _ in
            if isInside, element.name == name { isInside = false; found = true }
        }, characters: { text in
            if isInside { value += text }
        })
        let trimmed = StructuredText.collapsingWhitespace(value)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The parts the document part names: its styles, numbering, and notes.
    func relatedParts(of documentPath: String) -> (styles: String?, numbering: String?, footnotes: String?, endnotes: String?) {
        let documentRelationships = relationships(of: documentPath)
        let directory = (documentPath as NSString).deletingLastPathComponent
        func part(_ suffix: String) -> String? {
            documentRelationships.first { $0.type.hasSuffix(suffix) }.flatMap { Self.resolve($0.target, relativeTo: directory) }
        }
        return (part("/styles"), part("/numbering"), part("/footnotes"), part("/endnotes"))
    }

    /// The relationships of the part at `path`, or of the package itself
    /// for an empty path. External targets (web links) are left out.
    func relationships(of path: String) -> [(type: String, target: String)] {
        let directory = (path as NSString).deletingLastPathComponent
        let file = (path as NSString).lastPathComponent
        let relsPath = directory.isEmpty ? "_rels/\(file).rels" : "\(directory)/_rels/\(file).rels"
        guard let data = read(relsPath) else { return [] }
        var result: [(type: String, target: String)] = []
        try? OOXMLEventParser.parse(data, start: { element, attributes, _ in
            if element.name == "Relationship", attributes["TargetMode"]?.lowercased() != "external",
               let type = attributes["Type"], let target = attributes["Target"] {
                result.append((type: type, target: target))
            }
            return false
        }, end: { _, _ in }, characters: { _ in })
        return result
    }

    /// A relationship's target as a path from the package's root.
    static func resolve(_ target: String, relativeTo directory: String) -> String? {
        let decoded = target.removingPercentEncoding ?? target
        let joined = decoded.hasPrefix("/") ? decoded : (directory.isEmpty ? decoded : "\(directory)/\(decoded)")
        var components: [Substring] = []
        for component in joined.split(separator: "/") {
            switch component {
            case ".": continue
            case "..":
                guard !components.isEmpty else { return nil }
                components.removeLast()
            default: components.append(component)
            }
        }
        return components.isEmpty ? nil : components.joined(separator: "/")
    }

    /// The part at `path`, if it's there and not too large.
    func read(_ path: String) -> Data? {
        guard let url = ZIPExtractor.entryURL(forEntryNamed: path, in: root),
              let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize,
              size > 0, size <= Self.maxPartBytes else { return nil }
        return try? Data(contentsOf: url)
    }
}

// MARK: - Styles

/// The paragraph styles a document defines, as far as reading needs them:
/// which are headings, which is the title, and which carry numbering.
nonisolated struct DOCXStyles {
    nonisolated struct Style {
        var name: String?
        var basedOn: String?
        var outlineLevel: Int?
        var numberingID: Int?
        var listLevel: Int?
    }

    var styles: [String: Style] = [:]
    var defaultParagraphStyle: String?

    /// The styles from `styleID` up through the ones it's based on.
    private func chain(from styleID: String?) -> [Style] {
        var result: [Style] = []
        var next = styleID
        var seen = Set<String>()
        while let id = next, seen.insert(id).inserted, let style = styles[id], result.count < 32 {
            result.append(style)
            next = style.basedOn
        }
        return result
    }

    /// The heading level (1 for the topmost) of a paragraph in this style:
    /// by the outline level the style or a style it's based on sets, or else
    /// by a built-in heading's name, which Word stores in English in every
    /// language. Nil for body text.
    func headingLevel(of styleID: String?) -> Int? {
        for style in chain(from: styleID) {
            if let level = style.outlineLevel {
                return (0...8).contains(level) ? level + 1 : nil
            }
            if let name = style.name?.lowercased(), name.hasPrefix("heading "),
               let level = Int(name.dropFirst("heading ".count)), (1...9).contains(level) {
                return level
            }
        }
        return nil
    }

    /// Whether the style is the built-in `Title` or based on it.
    func isTitle(_ styleID: String?) -> Bool {
        chain(from: styleID).contains { $0.name?.lowercased() == "title" }
    }

    /// The list a paragraph in this style is numbered in, if the style
    /// numbers its paragraphs.
    func numbering(of styleID: String?) -> (id: Int?, level: Int?) {
        let lineage = chain(from: styleID)
        return (lineage.lazy.compactMap(\.numberingID).first, lineage.lazy.compactMap(\.listLevel).first)
    }

    static func parse(_ data: Data) -> DOCXStyles {
        var result = DOCXStyles()
        var current: (id: String, style: Style, isParagraph: Bool, isDefault: Bool)?
        try? OOXMLEventParser.parse(data, start: { element, attributes, path in
            guard element.space == .word else { return false }
            if DOCXPartReader.revisionHistory.contains(element.name) || element.name == "tblStylePr" { return true }
            let parent = path.last { $0.space == .word }?.name
            switch element.name {
            case "style":
                current = (
                    id: attributes["styleId"] ?? "", style: Style(),
                    isParagraph: (attributes["type"] ?? "paragraph") == "paragraph",
                    isDefault: OOXMLEventParser.isOn(attributes["default"], absent: false)
                )
            case "name" where parent == "style":
                current?.style.name = attributes["val"]
            case "basedOn" where parent == "style":
                current?.style.basedOn = attributes["val"]
            case "outlineLvl" where parent == "pPr":
                current?.style.outlineLevel = attributes["val"].flatMap { Int($0) }
            case "numId" where parent == "numPr":
                current?.style.numberingID = attributes["val"].flatMap { Int($0) }
            case "ilvl" where parent == "numPr":
                current?.style.listLevel = attributes["val"].flatMap { Int($0) }
            default:
                break
            }
            return false
        }, end: { element, _ in
            guard element.space == .word, element.name == "style", let style = current else { return }
            current = nil
            // Character and table styles don't name paragraphs, except a
            // numbering style, which lists link to by its ID.
            guard !style.id.isEmpty else { return }
            result.styles[style.id] = style.style
            if style.isParagraph, style.isDefault { result.defaultParagraphStyle = style.id }
        }, characters: { _ in })
        return result
    }
}

// MARK: - Numbering

/// The list definitions of a document's numbering part.
nonisolated struct DOCXNumbering {
    nonisolated struct Level {
        var start = 1
        var format = "decimal"
        var text = ""
        /// Whether every number in the label is drawn as a decimal
        /// ("legal" numbering).
        var isLegal = false
    }

    /// Each abstract list's levels, by level.
    var abstractLists: [Int: [Int: Level]] = [:]
    /// Abstract lists that take their levels from a numbering style.
    var styleLinks: [Int: String] = [:]
    /// Each list instance's abstract list and the levels it starts over.
    var lists: [Int: (abstract: Int, startOverrides: [Int: Int])] = [:]

    static func parse(_ data: Data) -> DOCXNumbering {
        var result = DOCXNumbering()
        var abstract: Int?
        var level: (index: Int, definition: Level)?
        var list: (id: Int, abstract: Int?, overrides: [Int: Int])?
        var overrideLevel: Int?
        try? OOXMLEventParser.parse(data, start: { element, attributes, path in
            guard element.space == .word else { return false }
            let parent = path.last { $0.space == .word }?.name
            let value = attributes["val"]
            switch element.name {
            case "abstractNum":
                abstract = attributes["abstractNumId"].flatMap { Int($0) }
            case "lvl" where parent == "abstractNum":
                if let index = attributes["ilvl"].flatMap({ Int($0) }) {
                    level = (index: index, definition: Level())
                } else {
                    level = nil
                }
            case "start" where parent == "lvl":
                if let start = value.flatMap({ Int($0) }) { level?.definition.start = start }
            case "numFmt" where parent == "lvl":
                // Alternate content offers a custom format first and a
                // standard one after it, which is the one kept.
                if let value { level?.definition.format = value }
            case "lvlText" where parent == "lvl":
                level?.definition.text = value ?? ""
            case "isLgl" where parent == "lvl":
                level?.definition.isLegal = OOXMLEventParser.isOn(value)
            case "numStyleLink" where parent == "abstractNum":
                if let abstract, let value { result.styleLinks[abstract] = value }
            case "num":
                if let id = attributes["numId"].flatMap({ Int($0) }) {
                    list = (id: id, abstract: nil, overrides: [:])
                } else {
                    list = nil
                }
            case "abstractNumId" where parent == "num":
                list?.abstract = value.flatMap { Int($0) }
            case "lvlOverride" where parent == "num":
                overrideLevel = attributes["ilvl"].flatMap { Int($0) }
            case "startOverride" where parent == "lvlOverride":
                if let overrideLevel, let start = value.flatMap({ Int($0) }) { list?.overrides[overrideLevel] = start }
            default:
                break
            }
            return false
        }, end: { element, path in
            guard element.space == .word else { return }
            let parent = path.last { $0.space == .word }?.name
            switch element.name {
            case "lvl" where parent == "abstractNum":
                if let abstract, let level { result.abstractLists[abstract, default: [:]][level.index] = level.definition }
                level = nil
            case "abstractNum":
                abstract = nil
            case "num":
                if let list, let target = list.abstract {
                    result.lists[list.id] = (abstract: target, startOverrides: list.overrides)
                }
                list = nil
            default:
                break
            }
        }, characters: { _ in })
        return result
    }
}

/// Numbers a document's list paragraphs as Word draws them, counting each
/// list's levels as paragraphs go by.
nonisolated struct DOCXListCounter {
    let numbering: DOCXNumbering
    let styles: DOCXStyles
    private var counters: [Int: [Int: Int]] = [:]
    private var startedLists = Set<Int>()

    init(numbering: DOCXNumbering, styles: DOCXStyles) {
        self.numbering = numbering
        self.styles = styles
    }

    /// The label of the next paragraph in list `id` at `level` (0 for the
    /// outermost): `3.`, `b)`, `1.2.`, or empty for a bullet. Nil for a
    /// list the document doesn't define.
    mutating func label(list id: Int, level: Int) -> String? {
        guard let list = numbering.lists[id], let abstract = abstractList(list.abstract),
              let levels = numbering.abstractLists[abstract] else { return nil }
        let level = min(max(level, 0), 8)
        if startedLists.insert(id).inserted {
            for (overridden, start) in list.startOverrides {
                counters[abstract, default: [:]][overridden] = start - 1
            }
        }
        let definition = levels[level] ?? Level()
        let current = counters[abstract]?[level].map { $0 + 1 } ?? definition.start
        counters[abstract, default: [:]][level] = current
        for deeper in 0...8 where deeper > level {
            counters[abstract]?[deeper] = nil
        }
        guard definition.format != "bullet", definition.format != "none" else { return "" }

        var label = ""
        var characters = definition.text[...]
        while let character = characters.popFirst() {
            guard character == "%", let digit = characters.first?.wholeNumberValue, (1...9).contains(digit) else {
                label.append(character)
                continue
            }
            characters.removeFirst()
            let shown = digit - 1
            let value = shown == level ? current : counters[abstract]?[shown] ?? levels[shown]?.start ?? 1
            let format = definition.isLegal ? "decimal" : levels[shown]?.format ?? "decimal"
            label += Self.format(value, as: format)
        }
        return label.trimmingCharacters(in: .whitespaces)
    }

    private typealias Level = DOCXNumbering.Level

    /// The abstract list whose levels apply: a list linked to a numbering
    /// style takes that style's list's levels.
    private func abstractList(_ abstract: Int) -> Int? {
        guard numbering.abstractLists[abstract] == nil, let style = numbering.styleLinks[abstract] else {
            return abstract
        }
        guard let linked = styles.numbering(of: style).id, let list = numbering.lists[linked],
              numbering.abstractLists[list.abstract] != nil else { return nil }
        return list.abstract
    }

    /// `value` drawn in one of Word's number formats; decimal for formats
    /// not drawn here.
    static func format(_ value: Int, as format: String) -> String {
        switch format {
        case "bullet", "none":
            return ""
        case "decimalZero":
            return value >= 0 && value < 10 ? "0\(value)" : String(value)
        case "upperRoman", "lowerRoman":
            guard let numeral = roman(value) else { return String(value) }
            return format == "upperRoman" ? numeral : numeral.lowercased()
        case "upperLetter", "lowerLetter":
            guard value > 0 else { return String(value) }
            // Past `z`, Word doubles the letter: `aa`, `bb`.
            let letter = Character(Unicode.Scalar(UInt8(ascii: "A") + UInt8((value - 1) % 26)))
            let letters = String(repeating: letter, count: min((value - 1) / 26 + 1, 8))
            return format == "upperLetter" ? letters : letters.lowercased()
        case "ordinal":
            let suffix: String
            switch (value % 100, value % 10) {
            case (11...13, _): suffix = "th"
            case (_, 1): suffix = "st"
            case (_, 2): suffix = "nd"
            case (_, 3): suffix = "rd"
            default: suffix = "th"
            }
            return "\(value)\(suffix)"
        default:
            return String(value)
        }
    }

    private static func roman(_ value: Int) -> String? {
        guard (1...3999).contains(value) else { return nil }
        let numerals: [(Int, String)] = [
            (1000, "M"), (900, "CM"), (500, "D"), (400, "CD"), (100, "C"), (90, "XC"),
            (50, "L"), (40, "XL"), (10, "X"), (9, "IX"), (5, "V"), (4, "IV"), (1, "I"),
        ]
        var remaining = value
        var result = ""
        for (amount, numeral) in numerals {
            while remaining >= amount {
                result += numeral
                remaining -= amount
            }
        }
        return result
    }
}

// MARK: - Document and notes

/// Reads the document part, or a footnotes or endnotes part, as blocks.
nonisolated struct DOCXPartReader {
    nonisolated enum Mode { case body, notes }

    /// Elements that record an earlier state of the document (tracked
    /// formatting changes and the like): never read, so their old styles
    /// and numbering don't apply.
    static let revisionHistory: Set<String> = [
        "pPrChange", "rPrChange", "sectPrChange", "tblPrChange", "tblPrExChange",
        "trPrChange", "tcPrChange", "tblGridChange", "numberingChange",
    ]

    /// Elements whose content is never read: deleted and moved-away text,
    /// and the revision history.
    private static let unreadElements: Set<String> = revisionHistory.union([
        "del", "moveFrom", "delText", "delInstrText",
    ])

    /// Fields whose results aren't read: tables of contents and of
    /// authorities, indexes, and page numbers.
    private static let unreadFields: Set<String> = ["TOC", "TOA", "INDEX", "PAGE", "NUMPAGES", "SECTIONPAGES"]

    nonisolated private struct Paragraph {
        var text = ""
        var styleID: String?
        var outlineLevel: Int?
        var listID: Int?
        var listLevel: Int?
        var markDeleted = false
        /// The blocks of text boxes anchored in this paragraph, read after it.
        var anchored: [TextBlock] = []
    }

    nonisolated private struct Field {
        var instruction = ""
        var inResult = false
        var isRead = true
    }

    /// Where finished blocks go: the document, or the innermost table
    /// cell, text box, or note being read.
    nonisolated private struct Sink {
        nonisolated enum Kind { case cell, textBox, note(id: String) }
        var kind: Kind
        var blocks: [TextBlock] = []
    }

    let mode: Mode
    let styles: DOCXStyles
    private var lists: DOCXListCounter

    private(set) var blocks: [TextBlock] = []
    /// The notes the body cites, in order.
    private(set) var noteReferences: [(isEndnote: Bool, id: String)] = []
    /// A notes part's notes, by ID.
    private(set) var notes: [String: [TextBlock]] = [:]
    private(set) var titleStyleText: String?

    private var paragraphs: [Paragraph] = []
    private var sinks: [Sink] = []
    /// For each open table, whether its first cell with text is still to come.
    private var tables: [Bool] = []
    private var fields: [Field] = []
    /// For each open run, whether it's hidden.
    private var hiddenRuns: [Bool] = []
    /// For each open content control, whether its content is skipped.
    private var contentControls: [Bool] = []
    private var inText = false
    private var inInstruction = false
    /// Text of paragraphs whose marks were deleted, joining the next one.
    private var joinedText = ""

    init(mode: Mode, styles: DOCXStyles, numbering: DOCXNumbering) {
        self.mode = mode
        self.styles = styles
        lists = DOCXListCounter(numbering: numbering, styles: styles)
    }

    static func read(_ data: Data, mode: Mode, styles: DOCXStyles, numbering: DOCXNumbering) throws -> DOCXPartReader {
        var reader = DOCXPartReader(mode: mode, styles: styles, numbering: numbering)
        try OOXMLEventParser.parse(data, start: { element, attributes, path in
            reader.start(element, attributes, path)
        }, end: { element, path in
            reader.end(element, path)
        }, characters: { text in
            reader.characters(text)
        })
        reader.finish()
        return reader
    }

    // MARK: Events

    /// Handles an element's start; returns whether to skip its content.
    private mutating func start(_ element: OOXMLElement, _ attributes: [String: String], _ path: [OOXMLElement]) -> Bool {
        switch element.space {
        case .compatibility:
            // Alternate content: the first choice is read, the fallback,
            // which repeats it for older readers, isn't.
            return element.name == "Fallback"
        case .math:
            if element.name == "t" { inText = true }
            return false
        case .other:
            return false
        case .word:
            break
        }
        let wordPath = path.filter { $0.space == .word }
        let parent = wordPath.last?.name
        let grandparent = wordPath.dropLast().last?.name
        let name = element.name
        let value = attributes["val"]

        if name == "del" || name == "moveFrom", parent == "rPr", grandparent == "pPr" {
            // The paragraph's mark is deleted: it joins the next paragraph.
            if !paragraphs.isEmpty { paragraphs[paragraphs.count - 1].markDeleted = true }
            return false
        }
        if name == "del", parent == "trPr" { return false }
        if Self.unreadElements.contains(name) { return true }

        switch name {
        case "p":
            paragraphs.append(Paragraph())
        case "pStyle" where parent == "pPr":
            updateParagraph { $0.styleID = value }
        case "outlineLvl" where parent == "pPr":
            updateParagraph { $0.outlineLevel = value.flatMap { Int($0) } }
        case "numId" where parent == "numPr":
            updateParagraph { $0.listID = value.flatMap { Int($0) } }
        case "ilvl" where parent == "numPr":
            updateParagraph { $0.listLevel = value.flatMap { Int($0) } }
        case "r":
            hiddenRuns.append(false)
        case "vanish", "specVanish":
            if parent == "rPr", grandparent == "r", OOXMLEventParser.isOn(value), !hiddenRuns.isEmpty {
                hiddenRuns[hiddenRuns.count - 1] = true
            }
        case "t" where parent == "r":
            inText = true
        case "instrText" where parent == "r":
            inInstruction = true
        case "tab", "ptab", "br", "cr":
            if parent == "r" { append(" ") }
        case "noBreakHyphen" where parent == "r":
            append("\u{2011}")
        case "softHyphen" where parent == "r":
            append("\u{00AD}")
        case "sym" where parent == "r":
            appendSymbol(font: attributes["font"], code: attributes["char"])
        case "fldChar":
            switch attributes["fldCharType"] {
            case "begin":
                if fields.count < 64 { fields.append(Field()) }
            case "separate":
                if let last = fields.indices.last {
                    fields[last].inResult = true
                    fields[last].isRead = Self.readsResult(of: fields[last].instruction)
                }
            case "end":
                _ = fields.popLast()
            default:
                break
            }
        case "fldSimple":
            let instruction = attributes["instr"] ?? ""
            fields.append(Field(instruction: instruction, inResult: true, isRead: Self.readsResult(of: instruction)))
        case "footnoteReference" where mode == .body:
            if let id = attributes["id"] { noteReferences.append((isEndnote: false, id: id)) }
        case "endnoteReference" where mode == .body:
            if let id = attributes["id"] { noteReferences.append((isEndnote: true, id: id)) }
        case "tbl":
            tables.append(true)
        case "tc":
            sinks.append(Sink(kind: .cell))
        case "txbxContent":
            sinks.append(Sink(kind: .textBox))
        case "footnote", "endnote":
            guard mode == .notes else { break }
            // Separators and continuation notices are drawing, not notes.
            guard (attributes["type"] ?? "normal") == "normal" else { return true }
            sinks.append(Sink(kind: .note(id: attributes["id"] ?? "")))
        case "sdt":
            contentControls.append(false)
        case "docPartGallery" where parent == "docPartObj":
            // A table of contents or bibliography built as a content control.
            if let value, value.localizedCaseInsensitiveContains("Table of Contents") || value == "Bibliographies" {
                skipContentControl()
            }
        case "showingPlcHdr" where parent == "sdtPr":
            if OOXMLEventParser.isOn(value) { skipContentControl() }
        case "sdtContent":
            return contentControls.last == true
        default:
            break
        }
        return false
    }

    private mutating func end(_ element: OOXMLElement, _ path: [OOXMLElement]) {
        switch element.space {
        case .math:
            if element.name == "t" { inText = false }
            return
        case .word:
            break
        case .compatibility, .other:
            return
        }
        switch element.name {
        case "t":
            inText = false
        case "instrText":
            inInstruction = false
        case "r":
            _ = hiddenRuns.popLast()
        case "p":
            endParagraph()
        case "tc":
            endCell()
        case "tbl":
            _ = tables.popLast()
        case "txbxContent":
            guard let sink = sinks.popLast() else { return }
            if paragraphs.isEmpty {
                sink.blocks.forEach { emit($0) }
            } else {
                paragraphs[paragraphs.count - 1].anchored += sink.blocks
            }
        case "footnote", "endnote":
            guard mode == .notes, let sink = sinks.popLast(), case .note(let id) = sink.kind else { return }
            notes[id] = sink.blocks
        case "fldSimple":
            _ = fields.popLast()
        case "sdt":
            _ = contentControls.popLast()
        default:
            break
        }
    }

    private mutating func characters(_ text: String) {
        if inText {
            append(text)
        } else if inInstruction, let last = fields.indices.last, !fields[last].inResult,
                  fields[last].instruction.utf16.count < 1024 {
            fields[last].instruction += text
        }
    }

    private mutating func finish() {
        let joined = StructuredText.collapsingWhitespace(joinedText)
        if !joined.isEmpty { emit(TextBlock(joined)) }
        joinedText = ""
    }

    // MARK: Text

    private var showsText: Bool {
        hiddenRuns.last != true && fields.allSatisfy { $0.inResult && $0.isRead }
    }

    private mutating func append(_ text: String) {
        guard !paragraphs.isEmpty, showsText else { return }
        paragraphs[paragraphs.count - 1].text += text
    }

    private mutating func appendSymbol(font: String?, code: String?) {
        guard let code = code.flatMap({ UInt32($0, radix: 16) }) else { return }
        let isSymbolFont = font?.lowercased() == "symbol"
        if isSymbolFont {
            if let character = SymbolFont.character(for: code) { append(String(character)) }
        } else if !(0xF000...0xF0FF).contains(code), let scalar = Unicode.Scalar(code) {
            // Other symbol fonts (Wingdings and the like) draw pictures.
            append(String(Character(scalar)))
        }
    }

    private mutating func updateParagraph(_ update: (inout Paragraph) -> Void) {
        guard !paragraphs.isEmpty else { return }
        update(&paragraphs[paragraphs.count - 1])
    }

    private mutating func skipContentControl() {
        if !contentControls.isEmpty { contentControls[contentControls.count - 1] = true }
    }

    private static func readsResult(of instruction: String) -> Bool {
        let keyword = instruction.split(whereSeparator: \.isWhitespace).first.map { $0.uppercased() } ?? ""
        return !unreadFields.contains(keyword)
    }

    // MARK: Blocks

    private mutating func emit(_ block: TextBlock) {
        if sinks.isEmpty {
            blocks.append(block)
        } else {
            sinks[sinks.count - 1].blocks.append(block)
        }
    }

    private mutating func endParagraph() {
        guard let paragraph = paragraphs.popLast() else { return }
        if paragraph.markDeleted {
            joinedText += paragraph.text + " "
            paragraph.anchored.forEach { emit($0) }
            return
        }
        let text = StructuredText.collapsingWhitespace(joinedText + paragraph.text)
        joinedText = ""

        let styleID = paragraph.styleID ?? styles.defaultParagraphStyle
        let styleList = styles.numbering(of: styleID)
        var label = ""
        if let listID = paragraph.listID ?? styleList.id, listID != 0 {
            label = lists.label(list: listID, level: paragraph.listLevel ?? styleList.level ?? 0) ?? ""
        }

        if !text.isEmpty {
            // Headings are the document's own: not in a table, a text box,
            // or a note.
            var headingLevel: Int?
            if mode == .body, sinks.isEmpty {
                if let level = paragraph.outlineLevel {
                    headingLevel = (0...8).contains(level) ? level + 1 : nil
                } else {
                    headingLevel = styles.headingLevel(of: styleID)
                }
                if styles.isTitle(styleID) {
                    headingLevel = 1
                    if titleStyleText == nil { titleStyleText = text }
                }
            }
            let labeled = StructuredText.hasLetterOrDigit(label) ? "\(label) \(text)" : text
            emit(TextBlock(labeled, headingLevel: headingLevel))
        }
        paragraph.anchored.forEach { emit($0) }
    }

    private mutating func endCell() {
        guard var sink = sinks.popLast() else { return }
        for index in sink.blocks.indices { sink.blocks[index].isInTable = true }
        if let last = sink.blocks.indices.last {
            sink.blocks[last].isInTable = false
            sink.blocks[last].isTableCell = true
            if tables.last == true {
                sink.blocks[last].startsTable = true
                tables[tables.count - 1] = false
            }
        }
        sink.blocks.forEach { emit($0) }
    }
}

// MARK: - XML events

/// The namespaces whose elements Word documents are read by.
nonisolated enum OOXMLSpace: Equatable {
    case word, math, compatibility, other

    init(uri: String?) {
        switch uri {
        case "http://schemas.openxmlformats.org/wordprocessingml/2006/main",
             "http://purl.oclc.org/ooxml/wordprocessingml/main":
            self = .word
        case "http://schemas.openxmlformats.org/officeDocument/2006/math",
             "http://purl.oclc.org/ooxml/officeDocument/math":
            self = .math
        case "http://schemas.openxmlformats.org/markup-compatibility/2006":
            self = .compatibility
        default:
            self = .other
        }
    }
}

nonisolated struct OOXMLElement: Equatable {
    let space: OOXMLSpace
    let name: String
}

/// Streams an XML part's elements, by namespace and local name, to
/// closures. `start` returns whether to skip the element's content; the
/// skipped content reaches no closure. Attribute names lose their prefixes.
/// A cancelled task stops the parse and throws `CancellationError`.
///
/// `@unchecked Sendable` is safe here: an instance is made, used, and
/// dropped within one synchronous parse.
private final class OOXMLEventParser: NSObject, XMLParserDelegate, @unchecked Sendable {
    typealias Start = (OOXMLElement, [String: String], _ ancestors: [OOXMLElement]) -> Bool
    typealias End = (OOXMLElement, _ ancestors: [OOXMLElement]) -> Void

    nonisolated(unsafe) private let start: Start
    nonisolated(unsafe) private let end: End
    nonisolated(unsafe) private let characters: (String) -> Void
    nonisolated(unsafe) private var path: [OOXMLElement] = []
    nonisolated(unsafe) private var skipDepth = 0
    nonisolated(unsafe) private var events = 0
    nonisolated(unsafe) private var wasCancelled = false

    nonisolated private init(start: @escaping Start, end: @escaping End, characters: @escaping (String) -> Void) {
        self.start = start
        self.end = end
        self.characters = characters
        super.init()
    }

    nonisolated static func parse(
        _ data: Data,
        start: @escaping Start,
        end: @escaping End,
        characters: @escaping (String) -> Void
    ) throws {
        let delegate = OOXMLEventParser(start: start, end: end, characters: characters)
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = delegate
        parser.parse()
        if delegate.wasCancelled { throw CancellationError() }
    }

    /// Whether an on-off property is on: present without a value, or set to
    /// `true`, `on`, or `1`.
    nonisolated static func isOn(_ value: String?, absent: Bool = true) -> Bool {
        guard let value else { return absent }
        return !["0", "false", "off", "none"].contains(value.lowercased())
    }

    nonisolated func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?,
        attributes: [String: String]
    ) {
        events += 1
        if events % 4096 == 0, Task.isCancelled {
            wasCancelled = true
            parser.abortParsing()
            return
        }
        if skipDepth > 0 {
            skipDepth += 1
            return
        }
        let element = OOXMLElement(space: OOXMLSpace(uri: namespaceURI), name: elementName)
        let localAttributes = Dictionary(
            attributes.map { key, value in
                (key.split(separator: ":").last.map(String.init) ?? key, value)
            },
            uniquingKeysWith: { first, _ in first }
        )
        if start(element, localAttributes, path) {
            skipDepth = 1
            return
        }
        path.append(element)
    }

    nonisolated func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName: String?
    ) {
        if skipDepth > 0 {
            skipDepth -= 1
            return
        }
        guard let element = path.popLast() else { return }
        end(element, path)
    }

    nonisolated func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard skipDepth == 0 else { return }
        characters(string)
    }
}
