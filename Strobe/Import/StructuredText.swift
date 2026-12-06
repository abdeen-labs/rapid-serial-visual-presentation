import Foundation

/// A run of text an importer reads on its own: a paragraph, heading, list
/// item, or table cell, as Word, rich text, and HTML documents give them.
nonisolated struct TextBlock: Equatable, Sendable {
    var text: String
    /// The heading's level, 1 for the topmost; nil for a block that isn't a
    /// heading.
    var headingLevel: Int?
    /// Whether the block ends a table cell, which pauses like a clause mark
    /// rather than a sentence end.
    var isTableCell = false
    /// Whether the block is in a table cell without ending it: a cell's
    /// paragraph before its last.
    var isInTable = false
    /// Whether the block ends the first cell with text in its table.
    var startsTable = false

    init(
        _ text: String, headingLevel: Int? = nil,
        isTableCell: Bool = false, isInTable: Bool = false, startsTable: Bool = false
    ) {
        self.text = text
        self.headingLevel = headingLevel
        self.isTableCell = isTableCell
        self.isInTable = isInTable
        self.startsTable = startsTable
    }
}

/// The words, chapters, and block ends of a document read as blocks.
nonisolated struct StructuredTextResult {
    let words: [String]
    let chapters: [Chapter]
    var blockEnds: BlockEnds
    /// The document's only level-1 heading, when it's the first block with
    /// words: a title the document gives itself.
    let leadingTitle: String?
}

/// Turns a document's blocks into words, as the Markdown importer does:
/// each block is tokenized on its own, so neither a hyphen fragment nor a
/// number unit joins words across blocks; each block's last word is a
/// block end (a table cell's a cell end); and each heading with words is a
/// chapter.
nonisolated enum StructuredText {

    /// How many blocks are read between cancellation checks.
    private static let blocksPerCancellationCheck = 256

    static func assemble(_ blocks: [TextBlock]) throws -> StructuredTextResult {
        var words: [String] = []
        var chapters: [Chapter] = []
        var blockEnds = BlockEnds()
        var firstBlock: TextBlock?
        var levelOneHeadings = 0
        // A table's last cell ends a block, not just a cell: it's known once
        // something other than that table's cells follows, or another table
        // starts.
        var lastCellEnd: Int?

        for (index, block) in blocks.enumerated() {
            if index % blocksPerCancellationCheck == 0 { try Task.checkCancellation() }
            let start = words.count
            words.append(contentsOf: Tokenizer.tokenize(block.text))
            guard words.count > start else { continue }
            let isInTable = block.isTableCell || block.isInTable
            if let cell = lastCellEnd, !isInTable || block.startsTable {
                blockEnds.mark(cell, as: .block)
            }
            if block.isTableCell {
                lastCellEnd = words.count - 1
            } else if !isInTable {
                lastCellEnd = nil
            }
            blockEnds.mark(words.count - 1, as: block.isTableCell ? .cell : .block)
            if firstBlock == nil { firstBlock = block }
            guard let level = block.headingLevel else { continue }
            if level == 1 { levelOneHeadings += 1 }
            chapters.append(Chapter(title: collapsingWhitespace(block.text), wordIndex: start))
        }
        if let cell = lastCellEnd { blockEnds.mark(cell, as: .block) }

        let leadingTitle = firstBlock.flatMap { block in
            block.headingLevel == 1 && levelOneHeadings == 1 ? collapsingWhitespace(block.text) : nil
        }
        return StructuredTextResult(words: words, chapters: chapters, blockEnds: blockEnds, leadingTitle: leadingTitle)
    }

    /// `text` on one line, its runs of whitespace as single spaces.
    static func collapsingWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Whether `text` has a letter or a digit: a list label without one is
    /// a bullet, which isn't read.
    static func hasLetterOrDigit(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0.properties.isAlphabetic || $0.properties.numericType != nil }
    }
}

/// The characters of the Symbol font, which Word and rich text documents
/// write as codes in the font's own range rather than as Unicode.
nonisolated enum SymbolFont {

    /// The character a Symbol font code stands for, or nil for one that
    /// doesn't read as text. Codes may be given in the private-use range
    /// Word uses (U+F020 to U+F0FF) or as single bytes.
    static func character(for code: UInt32) -> Character? {
        let byte = code >= 0xF000 && code <= 0xF0FF ? code - 0xF000 : code
        guard byte <= 0xFF else { return nil }
        if let greek = greekLetter(byte) { return greek }
        if let symbol = symbols[UInt8(byte)] { return symbol }
        // Digits and most punctuation are where ASCII has them.
        guard (0x20...0x7E).contains(byte), byte != 0x60 else { return nil }
        return Character(Unicode.Scalar(UInt8(byte)))
    }

    /// The Greek letters, which the font places where Latin letters are.
    private static func greekLetter(_ byte: UInt32) -> Character? {
        let upper: [UInt32: UInt32] = [
            0x41: 0x391, 0x42: 0x392, 0x43: 0x3A7, 0x44: 0x394, 0x45: 0x395, 0x46: 0x3A6,
            0x47: 0x393, 0x48: 0x397, 0x49: 0x399, 0x4B: 0x39A, 0x4C: 0x39B, 0x4D: 0x39C,
            0x4E: 0x39D, 0x4F: 0x39F, 0x50: 0x3A0, 0x51: 0x398, 0x52: 0x3A1, 0x53: 0x3A3,
            0x54: 0x3A4, 0x55: 0x3A5, 0x57: 0x3A9, 0x58: 0x39E, 0x59: 0x3A8, 0x5A: 0x396,
        ]
        let scalar: UInt32? = switch byte {
        case 0x4A: 0x3D1 // theta symbol
        case 0x56: 0x3C2 // final sigma
        case 0x6A: 0x3D5 // phi symbol
        case 0x76: 0x3D6 // pi symbol
        // Lowercase letters sit 0x20 above their capitals, as in Unicode.
        case 0x61...0x7A: upper[byte - 0x20].map { $0 + 0x20 }
        default: upper[byte]
        }
        return scalar.flatMap { Unicode.Scalar($0) }.map { Character($0) }
    }

    /// The other symbols that read as text.
    private static let symbols: [UInt8: Character] = [
        0x22: "\u{2200}", 0x24: "\u{2203}", 0x27: "\u{220B}", 0x2D: "\u{2212}",
        0x40: "\u{2245}", 0x5C: "\u{2234}", 0x5E: "\u{22A5}",
        0xA3: "\u{2264}", 0xA5: "\u{221E}", 0xAB: "\u{2194}", 0xAC: "\u{2190}",
        0xAD: "\u{2191}", 0xAE: "\u{2192}", 0xAF: "\u{2193}", 0xB0: "\u{00B0}",
        0xB1: "\u{00B1}", 0xB3: "\u{2265}", 0xB4: "\u{00D7}", 0xB5: "\u{221D}",
        0xB6: "\u{2202}", 0xB8: "\u{00F7}", 0xB9: "\u{2260}", 0xBA: "\u{2261}",
        0xBB: "\u{2248}", 0xBC: "\u{2026}", 0xC5: "\u{2295}", 0xC6: "\u{2205}",
        0xC7: "\u{2229}", 0xC8: "\u{222A}", 0xCE: "\u{2208}", 0xCF: "\u{2209}",
        0xD1: "\u{2207}", 0xD5: "\u{220F}", 0xD6: "\u{221A}", 0xD7: "\u{22C5}",
        0xD8: "\u{00AC}", 0xD9: "\u{2227}", 0xDA: "\u{2228}", 0xDB: "\u{21D4}",
        0xDE: "\u{21D2}", 0xE5: "\u{2211}", 0xF2: "\u{222B}",
    ]
}
