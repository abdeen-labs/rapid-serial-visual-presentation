import Foundation

/// Tokenizes plain text a paragraph at a time, recording where each
/// paragraph ends.
///
/// A paragraph ends at a blank line (or a Unicode paragraph separator). A
/// single line break is usually a hard wrap, not a block, so it doesn't
/// count. The words are the ones ``Tokenizer/tokenize(_:)`` gives for the
/// whole text, except that a number unit never joins across a paragraph
/// (`2000` ending one and `BCE` opening the next), as across an EPUB block.
/// A hyphenated fragment still carries across. A paragraph ending on one
/// records its end only if the fragment doesn't merge with the next word.
nonisolated enum PlainTextParagraphs {

    static func tokenize(_ text: String) -> (words: [String], blockEnds: BlockEnds) {
        let normalized = normalizingLineEnds(text)
        var words: [String] = []
        words.reserveCapacity(normalized.utf8.count / 6 + 1)
        var blockEnds = BlockEnds()
        var carry: String?
        var isFirst = true

        // Track contiguous non-blank paragraph ranges directly as slices of
        // `normalized` to avoid copying lines into a scratch string.
        var paraStart: String.Index? = nil
        var paraEnd: String.Index = normalized.startIndex

        func flushParagraph() {
            guard let start = paraStart else { return }
            let slice = normalized[start..<paraEnd]
            paraStart = nil
            let before = words.count
            let pending = carry
            Tokenizer.appendTokenizedText(slice, into: &words, carry: &carry, startsBlock: !isFirst)
            isFirst = false
            // A fragment the last paragraph ended on that didn't merge came
            // out as a word of its own: it ended that paragraph.
            if let pending, words.count > before, words[before] == pending {
                blockEnds.mark(before, as: .block)
            }
            if carry == nil, words.count > before { blockEnds.mark(words.count - 1, as: .block) }
        }

        let utf8 = normalized.utf8
        var i = utf8.startIndex
        let end = utf8.endIndex

        while i < end {
            let lineStart = i
            var hasNonWhitespace = false
            var lineHasNonASCII = false

            while i < end {
                let b = utf8[i]
                if b == 0x0A { break }
                if b < 0x80 {
                    if b != 0x20 && !(b >= 0x09 && b <= 0x0D) {
                        hasNonWhitespace = true
                    }
                } else {
                    lineHasNonASCII = true
                }
                utf8.formIndex(after: &i)
            }

            let lineEnd = i
            if !hasNonWhitespace && lineHasNonASCII {
                hasNonWhitespace = normalized[lineStart..<lineEnd].contains { !$0.isWhitespace }
            }

            if hasNonWhitespace {
                if paraStart == nil { paraStart = lineStart }
                paraEnd = lineEnd
            } else {
                flushParagraph()
            }

            if i < end {
                utf8.formIndex(after: &i) // skip '\n'
            }
        }

        flushParagraph()
        if let carry, !carry.isEmpty {
            words.append(carry)
            blockEnds.mark(words.count - 1, as: .block)
        }
        return (words, blockEnds)
    }

    /// `text` with `\r\n`, a lone `\r`, and U+2028 as `\n`, and U+2029 (a
    /// paragraph separator) as a blank line.
    static func normalizingLineEnds(_ text: String) -> String {
        // Fast UTF-8 byte check: '\r' is 0x0D; U+2028 is E2 80 A8; U+2029 is E2 80 A9.
        let utf8 = text.utf8
        var needsNormalization = false
        var i = utf8.startIndex
        let end = utf8.endIndex
        while i < end {
            let b = utf8[i]
            if b == 0x0D {
                needsNormalization = true
                break
            }
            if b == 0xE2 {
                let i1 = utf8.index(after: i)
                if i1 < end && utf8[i1] == 0x80 {
                    let i2 = utf8.index(after: i1)
                    if i2 < end && (utf8[i2] == 0xA8 || utf8[i2] == 0xA9) {
                        needsNormalization = true
                        break
                    }
                }
            }
            utf8.formIndex(after: &i)
        }
        guard needsNormalization else { return text }
        return text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n\n")
    }
}
