import Foundation

/// The words, chapters, and title read from a rich text document.
nonisolated struct RTFExtractionResult {
    let words: [String]
    let chapters: [Chapter]
    let title: String?
    var blockEnds: BlockEnds = .none
    /// Its author as one line (``AuthorNames``), from `\info\author`.
    var author: String? = nil
}

/// Reads a rich text document (`.rtf`, or the text of an `.rtfd` package)
/// as the text it shows.
///
/// A reader of its own rather than `NSAttributedString`'s: that one drops
/// what Strobe reads structure from (outline levels, the style sheet's
/// heading styles, footnotes, the document's title, and, on iOS, tables),
/// reads fields' codes and hidden text into the string, can't be cancelled
/// partway, and builds the whole attributed string, attachments included,
/// in memory. This one walks the bytes once, keeping only the text.
///
/// What's read, as ``TextBlock``s:
/// - Each paragraph is a block; a table cell's last paragraph ends a cell.
///   A paragraph is a heading when its outline level says so, set on the
///   paragraph or on its style, or when its style is named `heading 1` to
///   `heading 9`; every heading is a chapter.
/// - List labels as the document writes them (`1.`, `a)`); bullets aren't
///   read.
/// - Text in the document's code page or each font's character set,
///   Unicode escapes, and Symbol font characters.
/// - Fields as their results, except a table of contents or an index.
/// - Deleted text never; a deleted paragraph mark joins its paragraph to
///   the next.
/// - Footnotes and endnotes at the end, footnotes first, in order.
///
/// What isn't read: hidden text, headers and footers, pictures and other
/// objects, shapes and text boxes, annotations, and the document's
/// properties other than its title (`\info\title`), which titles it.
nonisolated enum RTFTextExtractor {

    /// The largest document read; rich text with pictures in it runs large.
    static let maxBytes = 256 << 20

    static func extractWordsAndChapters(from url: URL) throws -> RTFExtractionResult {
        let content = try read(try contents(of: url))
        let structured = try StructuredText.assemble(content.blocks)
        return RTFExtractionResult(
            words: structured.words,
            chapters: structured.chapters,
            title: content.title ?? structured.leadingTitle,
            blockEnds: structured.blockEnds,
            author: content.author.flatMap { AuthorNames.byline([$0]) }
        )
    }

    /// The rich text of a file, or of an `.rtfd` package's `TXT.rtf`.
    static func contents(of url: URL) throws -> Data {
        var isDirectory: ObjCBool = false
        var file = url
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
            file = url.appendingPathComponent("TXT.rtf")
        }
        guard let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= maxBytes,
              let data = try? Data(contentsOf: file, options: .mappedIfSafe) else {
            throw DocumentImportError.noReadableText
        }
        return data
    }

    /// The blocks of a rich text document, its notes last, and its title.
    static func read(_ data: Data) throws -> (blocks: [TextBlock], title: String?, author: String?) {
        let start = String(decoding: data.prefix(16), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        guard start.hasPrefix("{\\rtf") else { throw DocumentImportError.noReadableText }
        var reader = RTFReader()
        try data.withUnsafeBytes { try reader.parse($0) }
        return reader.finish()
    }
}

/// Walks rich text's groups, control words, and text, keeping each
/// paragraph's text and the state that says what it is.
nonisolated struct RTFReader {

    /// Where a group's text goes.
    nonisolated enum Destination: Equatable {
        case text
        case skip
        case fontTable
        case styleSheet
        /// The document's properties: only its title and author are read.
        case info
        case title
        case author
        case fieldInstruction
        case listText
        /// An embedded object: only its result is read.
        case object
        /// Text given twice (`\upr`): only the Unicode version is read.
        case unicodePair
    }

    nonisolated struct State {
        var destination = Destination.text
        /// The destination around a `\upr` group, which its `\ud` reads in.
        var outerDestination = Destination.text
        var hidden = false
        var deleted = false
        var unicodeSkip = 1
        var font: Int?
        var style = 0
        var outlineLevel: Int?
        var inTable = false
    }

    /// The body, or a note being read.
    nonisolated struct Target {
        /// The depth of the note's group; 0 for the body.
        var depth = 0
        var isEndnote = false
        var text = ""
        var label = ""
        var blocks: [TextBlock] = []
        /// The open table cell's paragraphs.
        var cell: [TextBlock] = []
        /// Whether the last paragraph was in a table.
        var inTableRun = false
    }

    nonisolated struct Font {
        var charset: Int?
        var codePage: Int?
        var name = ""
    }

    nonisolated struct StyleEntry {
        var depth: Int
        var number = 0
        var outlineLevel: Int?
        var name = ""
        var isParagraph = true
    }

    /// Groups nested deeper than this are skipped, bounding memory.
    private static let maxDepth = 512

    /// Destinations that hold no readable text.
    private static let skippedDestinations: Set<String> = [
        "colortbl", "pict", "header", "headerl", "headerr", "headerf", "footer", "footerl", "footerr",
        "footerf", "ftnsep", "ftnsepc", "ftncn", "aftnsep", "aftnsepc", "aftncn", "xe", "tc", "tcn",
        "txe", "rxe", "objdata", "objclass", "objname", "filetbl", "revtbl", "listtable",
        "listoverridetable", "rsidtbl", "datastore", "themedata", "colorschememapping", "latentstyles",
        "pgdsctbl", "private", "mmath", "mmathPr", "generator", "userprops", "docvar", "nonshppict",
        "shp", "shpgrp", "shprslt", "do", "pn", "xmlnstbl", "fchars", "lchars", "background",
    ]

    /// `\*` destinations that are read; any other is skipped.
    private static let readIgnorableDestinations: Set<String> = ["fldinst", "ud"]

    /// Fields whose results aren't read.
    private static let unreadFields: Set<String> = ["TOC", "TOA", "INDEX", "PAGE", "NUMPAGES", "SECTIONPAGES"]

    private var state = State()
    private var stack: [State] = []
    /// Groups opened past ``maxDepth``, still to close.
    private var overflow = 0
    private var targets = [Target()]
    private var footnotes: [TextBlock] = []
    private var endnotes: [TextBlock] = []
    private var fonts: [Int: Font] = [:]
    private var fontEntry: Int?
    private var defaultFont: Int?
    private var documentCodePage = 1252
    /// The heading level each heading style gives, by the style's number.
    private var headingStyles: [Int: Int] = [:]
    private var styleSheetDepth: Int?
    private var styleEntry: StyleEntry?
    private var fields: [(depth: Int, instruction: String)] = []
    private var title = ""
    private var author = ""
    private var pendingBytes: [UInt8] = []
    private var pendingFont: Int?
    /// Characters still to skip after a Unicode escape: its fallback.
    private var fallbackToSkip = 0
    private var ignorableDestination = false
    private var highSurrogate: UInt16?
    /// A picture attachment's group (`\NeXTGraphic`), and the depth it
    /// closed at: the attachment's mark that follows it isn't read.
    private var attachmentDepth: Int?
    private var attachmentClosedAtDepth: Int?

    init() {}

    // MARK: Parsing

    mutating func parse(_ buffer: UnsafeRawBufferPointer) throws {
        let count = buffer.count
        var i = 0
        while i < count {
            if i & 0xFFFF == 0 { try Task.checkCancellation() }
            let byte = buffer[i]
            switch byte {
            case UInt8(ascii: "{"):
                openGroup()
                i += 1
            case UInt8(ascii: "}"):
                closeGroup()
                i += 1
            case UInt8(ascii: "\\"):
                i += 1
                guard i < count else { break }
                let next = buffer[i]
                if Self.isLetter(next) {
                    let start = i
                    while i < count, Self.isLetter(buffer[i]), i - start < 32 { i += 1 }
                    let name = String(decoding: buffer[start..<i], as: UTF8.self)
                    var negative = false
                    if i + 1 < count, buffer[i] == UInt8(ascii: "-"), Self.isDigit(buffer[i + 1]) {
                        negative = true
                        i += 1
                    }
                    var value = 0
                    var digits = 0
                    while i < count, Self.isDigit(buffer[i]), digits < 10 {
                        value = value * 10 + Int(buffer[i] - UInt8(ascii: "0"))
                        digits += 1
                        i += 1
                    }
                    let parameter = digits > 0 ? (negative ? -value : value) : nil
                    if i < count, buffer[i] == UInt8(ascii: " ") { i += 1 }
                    if name == "bin" {
                        // Binary data, which may hold any byte.
                        flush()
                        i = min(count, i + max(0, parameter ?? 0))
                        continue
                    }
                    controlWord(name, parameter)
                } else if next == UInt8(ascii: "'") {
                    guard i + 2 < count else {
                        i = count
                        break
                    }
                    if let value = Self.hexValue(buffer[i + 1], buffer[i + 2]) { textByte(value) }
                    i += 3
                } else {
                    i += 1
                    controlSymbol(next)
                }
            case 0x0D, 0x0A, 0x00:
                i += 1
            case 0x09:
                text(" ")
                i += 1
            default:
                textByte(byte)
                i += 1
            }
        }
    }

    /// The document's blocks with its notes after them, and its title.
    mutating func finish() -> (blocks: [TextBlock], title: String?, author: String?) {
        flush()
        while targets.count > 1 { closeNote() }
        state.destination = .text
        endParagraph(endsCell: false)
        var body = targets[0]
        Self.closeCell(&body)
        let documentTitle = StructuredText.collapsingWhitespace(title)
        let documentAuthor = StructuredText.collapsingWhitespace(author)
        return (
            body.blocks + footnotes + endnotes,
            documentTitle.isEmpty ? nil : documentTitle,
            documentAuthor.isEmpty ? nil : documentAuthor
        )
    }

    // MARK: Groups

    private var depth: Int { stack.count }

    private mutating func openGroup() {
        flush()
        ignorableDestination = false
        fallbackToSkip = 0
        guard overflow == 0, depth < Self.maxDepth else {
            overflow += 1
            return
        }
        stack.append(state)
        if state.destination == .styleSheet, let sheet = styleSheetDepth, depth == sheet + 1 {
            styleEntry = StyleEntry(depth: depth)
        }
    }

    private mutating func closeGroup() {
        flush()
        ignorableDestination = false
        fallbackToSkip = 0
        if overflow > 0 {
            overflow -= 1
            return
        }
        guard let outer = stack.last else { return }
        let closing = depth
        if let entry = styleEntry, entry.depth == closing {
            if entry.isParagraph, state.destination != .skip,
               let level = Self.headingLevel(name: entry.name, outlineLevel: entry.outlineLevel) {
                headingStyles[entry.number] = level
            }
            styleEntry = nil
        }
        if styleSheetDepth == closing { styleSheetDepth = nil }
        while let field = fields.last, field.depth >= closing { fields.removeLast() }
        if targets.count > 1, let note = targets.last, note.depth >= closing { closeNote() }
        if attachmentDepth == closing {
            attachmentDepth = nil
            attachmentClosedAtDepth = closing - 1
        }
        stack.removeLast()
        state = outer
    }

    private mutating func closeNote() {
        endParagraph(endsCell: false)
        guard targets.count > 1 else { return }
        var note = targets.removeLast()
        Self.closeCell(&note)
        if note.isEndnote {
            endnotes += note.blocks
        } else {
            footnotes += note.blocks
        }
    }

    // MARK: Control words

    private mutating func controlWord(_ name: String, _ parameter: Int?) {
        flush()
        let isIgnorable = ignorableDestination
        ignorableDestination = false
        guard state.destination != .skip else { return }
        if isIgnorable, !Self.readIgnorableDestinations.contains(name) {
            state.destination = .skip
            return
        }
        if Self.skippedDestinations.contains(name) {
            state.destination = .skip
            return
        }
        let inFontTable = state.destination == .fontTable
        let inStyleSheet = state.destination == .styleSheet

        switch name {
        // Destinations
        case "fonttbl":
            state.destination = .fontTable
        case "stylesheet":
            state.destination = .styleSheet
            styleSheetDepth = depth
        case "info":
            state.destination = .info
        case "title":
            if state.destination == .info { state.destination = .title }
        case "author":
            if state.destination == .info { state.destination = .author }
        case "field":
            fields.append((depth: depth, instruction: ""))
        case "fldinst":
            state.destination = .fieldInstruction
        case "fldrslt":
            if let field = fields.last, !Self.readsResult(of: field.instruction) { state.destination = .skip }
        case "footnote":
            if state.destination == .text { targets.append(Target(depth: depth)) }
        case "ftnalt":
            if targets.count > 1 { targets[targets.count - 1].isEndnote = true }
        case "listtext", "pntext":
            state.destination = .listText
        case "object":
            state.destination = .object
        case "result":
            if state.destination == .object { state.destination = .text }
        case "upr":
            state.outerDestination = state.destination
            state.destination = .unicodePair
        case "ud":
            if state.destination == .unicodePair { state.destination = state.outerDestination }
        case "NeXTGraphic":
            state.destination = .skip
            attachmentDepth = depth

        // Fonts and code pages
        case "f":
            if inFontTable {
                fontEntry = parameter ?? 0
                fonts[parameter ?? 0] = Font()
            } else {
                state.font = parameter
            }
        case "fcharset":
            if inFontTable, let fontEntry { fonts[fontEntry]?.charset = parameter }
        case "cpg":
            if inFontTable, let fontEntry { fonts[fontEntry]?.codePage = parameter }
        case "deff":
            defaultFont = parameter
        case "ansicpg":
            if let parameter, parameter > 0 { documentCodePage = parameter }
        case "mac":
            documentCodePage = 10000
        case "pc":
            documentCodePage = 437
        case "pca":
            documentCodePage = 850

        // Styles and paragraphs
        case "s":
            if inStyleSheet { styleEntry?.number = parameter ?? 0 } else { state.style = parameter ?? 0 }
        case "cs", "ds", "ts":
            if inStyleSheet { styleEntry?.isParagraph = false }
        case "outlinelevel":
            if inStyleSheet { styleEntry?.outlineLevel = parameter } else { state.outlineLevel = parameter }
        case "pard":
            state.style = 0
            state.outlineLevel = nil
            state.inTable = false
        case "intbl":
            state.inTable = true
        case "itap":
            state.inTable = (parameter ?? 1) > 0

        // Characters
        case "plain":
            state.hidden = false
            state.deleted = false
            state.font = defaultFont
        case "v":
            state.hidden = (parameter ?? 1) != 0
        case "deleted":
            state.deleted = (parameter ?? 1) != 0
        case "uc":
            state.unicodeSkip = max(0, parameter ?? 1)
        case "u":
            if let parameter { unicode(parameter) }

        // Text
        case "par", "sect":
            endParagraph(endsCell: false)
        case "cell", "nestcell":
            endParagraph(endsCell: true)
        case "line", "tab", "page", "column", "softline", "softpage", "softcol", "emspace", "enspace", "qmspace":
            text(" ")
        case "lquote": text("\u{2018}")
        case "rquote": text("\u{2019}")
        case "ldblquote": text("\u{201C}")
        case "rdblquote": text("\u{201D}")
        case "bullet": text("\u{2022}")
        case "endash": text("\u{2013}")
        case "emdash": text("\u{2014}")
        default:
            break
        }
    }

    private mutating func controlSymbol(_ symbol: UInt8) {
        switch symbol {
        case UInt8(ascii: "*"):
            flush()
            ignorableDestination = true
        case UInt8(ascii: "~"):
            text(" ")
        case UInt8(ascii: "_"):
            text("\u{2011}")
        case UInt8(ascii: "\\"), UInt8(ascii: "{"), UInt8(ascii: "}"):
            textByte(symbol)
        case 0x0A, 0x0D:
            flush()
            endParagraph(endsCell: false)
        default:
            // `\-` (an optional hyphen), `\:`, `\|`.
            break
        }
    }

    // MARK: Text

    /// A Unicode escape, `\uN`: N is a signed 16-bit code unit.
    private mutating func unicode(_ parameter: Int) {
        let value = parameter < 0 ? parameter + 65536 : parameter
        guard (0...0xFFFF).contains(value) else { return }
        defer { fallbackToSkip = state.unicodeSkip }
        let unit = UInt16(value)
        if UTF16.isLeadSurrogate(unit) {
            highSurrogate = unit
            return
        }
        var scalar: Unicode.Scalar?
        if UTF16.isTrailSurrogate(unit), let high = highSurrogate {
            scalar = Unicode.Scalar(0x10000 + (UInt32(high - 0xD800) << 10) + UInt32(unit - 0xDC00))
        } else {
            scalar = Unicode.Scalar(unit)
        }
        highSurrogate = nil
        guard let scalar, scalar != "\u{FFFC}" else { return }
        if (0xF000...0xF0FF).contains(scalar.value) {
            // A symbol font's private-use code.
            if isSymbolFont(state.font), let character = SymbolFont.character(for: scalar.value) {
                append(String(character))
            }
            return
        }
        append(String(Character(scalar)))
    }

    /// Text a control word or symbol stands for. As a Unicode escape's
    /// fallback, it's skipped.
    private mutating func text(_ string: String) {
        flush()
        if fallbackToSkip > 0 {
            fallbackToSkip -= 1
            return
        }
        attachmentClosedAtDepth = nil
        append(string)
    }

    /// A byte of text in the current font's encoding, decoded with the
    /// bytes around it so multibyte code pages read.
    private mutating func textByte(_ byte: UInt8) {
        ignorableDestination = false
        if fallbackToSkip > 0 {
            fallbackToSkip -= 1
            return
        }
        if attachmentClosedAtDepth == depth, byte == 0xAC {
            attachmentClosedAtDepth = nil
            return
        }
        attachmentClosedAtDepth = nil
        switch state.destination {
        case .skip, .info, .object, .unicodePair:
            return
        case .text, .listText:
            if state.hidden || state.deleted { return }
        default:
            break
        }
        if pendingFont != state.font { flush() }
        pendingFont = state.font
        pendingBytes.append(byte)
    }

    private mutating func flush() {
        guard !pendingBytes.isEmpty else { return }
        let string = decode(pendingBytes, font: pendingFont)
        pendingBytes.removeAll(keepingCapacity: true)
        append(string)
    }

    /// Adds `string` wherever the current group's text goes.
    private mutating func append(_ string: String) {
        switch state.destination {
        case .text:
            guard !state.hidden, !state.deleted else { return }
            targets[targets.count - 1].text += string
        case .listText:
            guard !state.hidden, !state.deleted else { return }
            targets[targets.count - 1].label += string
        case .title:
            title += string
        case .author:
            author += string
        case .fieldInstruction:
            if let last = fields.indices.last, fields[last].instruction.utf16.count < 1024 {
                fields[last].instruction += string
            }
        case .fontTable:
            if let fontEntry { fonts[fontEntry]?.name += string }
        case .styleSheet:
            styleEntry?.name += string
        case .skip, .info, .object, .unicodePair:
            break
        }
    }

    private func isSymbolFont(_ font: Int?) -> Bool {
        guard let font = font.flatMap({ fonts[$0] }) else { return false }
        return font.name.lowercased().contains("symbol")
    }

    private func decode(_ bytes: [UInt8], font: Int?) -> String {
        let info = font.flatMap { fonts[$0] }
        if let info, info.charset == 2 {
            // A symbol font: Symbol's characters read; others draw pictures.
            guard isSymbolFont(font) else { return "" }
            return String(bytes.compactMap { SymbolFont.character(for: UInt32($0)) })
        }
        let codePage = info?.codePage ?? info?.charset.flatMap(Self.codePage(forCharset:)) ?? documentCodePage
        return Self.decode(bytes, codePage: codePage)
    }

    /// The Windows code page a font's character set (`\fcharsetN`) uses;
    /// nil for the document's own.
    private static func codePage(forCharset charset: Int) -> Int? {
        switch charset {
        case 0: 1252
        case 77: 10000
        case 128: 932
        case 129: 949
        case 130: 1361
        case 134: 936
        case 136: 950
        case 161: 1253
        case 162: 1254
        case 163: 1258
        case 177: 1255
        case 178: 1256
        case 186: 1257
        case 204: 1251
        case 222: 874
        case 238: 1250
        case 255: 437
        default: nil
        }
    }

    static func decode(_ bytes: [UInt8], codePage: Int) -> String {
        if codePage > 0 {
            let encoding = CFStringConvertWindowsCodepageToEncoding(UInt32(codePage))
            if encoding != kCFStringEncodingInvalidId,
               let string = String(bytes: bytes, encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))) {
                return string
            }
        }
        return String(bytes: bytes, encoding: .windowsCP1252) ?? String(decoding: bytes, as: UTF8.self)
    }

    // MARK: Paragraphs

    private mutating func endParagraph(endsCell: Bool) {
        guard state.destination == .text else { return }
        flush()
        if state.deleted, !endsCell {
            // A deleted paragraph mark: the paragraph runs on into the next.
            targets[targets.count - 1].text += " "
            return
        }
        let isBody = targets.count == 1
        // Taken out and put back, so its blocks are never copied.
        var target = targets.removeLast()
        defer { targets.append(target) }
        let text = StructuredText.collapsingWhitespace(target.text)
        let label = StructuredText.collapsingWhitespace(target.label)
        target.text = ""
        target.label = ""
        let inTable = state.inTable || endsCell
        if !inTable { Self.closeCell(&target) }

        if !text.isEmpty {
            var level: Int?
            if isBody, !inTable {
                if let outline = state.outlineLevel {
                    level = (0...8).contains(outline) ? outline + 1 : nil
                } else {
                    level = headingStyles[state.style]
                }
            }
            let labeled = StructuredText.hasLetterOrDigit(label) ? "\(label) \(text)" : text
            let block = TextBlock(labeled, headingLevel: level, isInTable: inTable)
            if inTable {
                target.cell.append(block)
            } else {
                target.blocks.append(block)
            }
        }
        if endsCell { Self.closeCell(&target) }
        if !inTable { target.inTableRun = false }
    }

    /// Moves the open cell's paragraphs to the target's blocks, the last
    /// ending the cell.
    private static func closeCell(_ target: inout Target) {
        guard let last = target.cell.indices.last else { return }
        target.cell[last].isInTable = false
        target.cell[last].isTableCell = true
        if !target.inTableRun {
            target.cell[last].startsTable = true
            target.inTableRun = true
        }
        target.blocks += target.cell
        target.cell = []
    }

    // MARK: Helpers

    /// A style's heading level: by its outline level, or else a built-in
    /// heading's name.
    private static func headingLevel(name: String, outlineLevel: Int?) -> Int? {
        if let outlineLevel { return (0...8).contains(outlineLevel) ? outlineLevel + 1 : nil }
        let normalized = name.trimmingCharacters(in: CharacterSet(charactersIn: "; ").union(.whitespacesAndNewlines)).lowercased()
        guard normalized.hasPrefix("heading "), let level = Int(normalized.dropFirst("heading ".count)),
              (1...9).contains(level) else {
            return nil
        }
        return level
    }

    private static func readsResult(of instruction: String) -> Bool {
        let keyword = instruction.split(whereSeparator: \.isWhitespace).first.map { $0.uppercased() } ?? ""
        return !unreadFields.contains(keyword)
    }

    private static func isLetter(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte) || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }

    private static func hexValue(_ high: UInt8, _ low: UInt8) -> UInt8? {
        func digit(_ byte: UInt8) -> UInt8? {
            switch byte {
            case UInt8(ascii: "0")...UInt8(ascii: "9"): byte - UInt8(ascii: "0")
            case UInt8(ascii: "a")...UInt8(ascii: "f"): byte - UInt8(ascii: "a") + 10
            case UInt8(ascii: "A")...UInt8(ascii: "F"): byte - UInt8(ascii: "A") + 10
            default: nil
            }
        }
        guard let high = digit(high), let low = digit(low) else { return nil }
        return high << 4 | low
    }
}
