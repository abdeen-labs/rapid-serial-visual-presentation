import Foundation
import os

/// Controls the level of text cleaning applied during import.
enum TextCleaningLevel: String, CaseIterable, Identifiable {
    static let storageKey = "textCleaningLevel"
    static let defaultValue: TextCleaningLevel = .standard

    case none
    case standard

    var id: String { rawValue }

    static func resolve(_ rawValue: String) -> TextCleaningLevel {
        TextCleaningLevel(rawValue: rawValue) ?? defaultValue
    }

    var displayName: String {
        switch self {
        case .none: "Off"
        case .standard: "Standard"
        }
    }

    var description: String {
        switch self {
        case .none: "Import text exactly as extracted."
        case .standard: "Removes page numbers, headers, footers, and common boilerplate."
        }
    }
}

// MARK: - Rule-based text cleaning engine

enum TextCleaner {
    nonisolated private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.abdeen.strobe",
        category: "TextCleaner"
    )

    /// Why a line was removed — logged for debugging.
    private enum RemovalReason: String {
        case repeatedHeader = "repeated header/footer"
        case pageNumber = "standalone page number"
        case pageOfPattern = "page-of pattern"
        case tocLeader = "TOC leader line"
        case isbn = "ISBN"
        case copyright = "copyright notice"
        case navigation = "navigation text"
        case publisher = "publisher boilerplate"
        case tabularData = "tabular data"
    }

    /// Cleans an array of page-level or section-level text strings.
    /// Cross-page analysis detects repeated headers/footers, then per-page rules strip boilerplate.
    nonisolated static func cleanPages(
        _ pages: [String], level: TextCleaningLevel, preserveOffsets: Bool = false
    ) -> [String] {
        guard level != .none else {
            logger.debug("Text cleaning: OFF")
            return pages
        }

        logger.info("Text cleaning: \(level.rawValue) — processing \(pages.count) pages")

        let repeatedPatterns = detectRepeatedPatterns(in: pages)
        let maxRepeatedBytes = repeatedPatterns.map(\.utf8.count).max() ?? 0
        if !repeatedPatterns.isEmpty {
            logger.info("Detected \(repeatedPatterns.count) repeated header/footer pattern(s)")
            for pattern in repeatedPatterns {
                logger.debug("  repeated pattern: \"\(pattern)\"")
            }
        }

        var totalRemoved = 0
        let result = pages.enumerated().map { (pageIndex, page) -> String in
            let (cleaned, removedCount) = cleanPage(
                page, repeatedPatterns: repeatedPatterns, maxRepeatedBytes: maxRepeatedBytes,
                pageIndex: pageIndex, preserveOffsets: preserveOffsets
            )
            totalRemoved += removedCount
            return cleaned
        }

        logger.info("Text cleaning complete — removed \(totalRemoved) line(s) across \(pages.count) page(s)")
        return result
    }

    /// Cleans a single text block (no cross-page analysis).
    nonisolated static func cleanText(_ text: String, level: TextCleaningLevel) -> String {
        guard level != .none else { return text }
        let (cleaned, _) = cleanPage(text, repeatedPatterns: [], pageIndex: nil)
        return cleaned
    }

    // MARK: - Cross-page repeated pattern detection

    /// Finds lines that appear (after digit-normalization) across many pages.
    /// These are almost certainly headers or footers.
    nonisolated private static func detectRepeatedPatterns(in pages: [String]) -> Set<String> {
        guard pages.count >= 3 else { return [] }

        var lineCounts: [String: Int] = [:]

        for page in pages {
            // Only the first 2 and last 2 non-empty lines can be header/footer
            // candidates, and a page needs at least 3 non-empty lines.
            var firstTwo: [Substring] = []
            firstTwo.reserveCapacity(2)
            var lastTwo0: Substring?
            var lastTwo1: Substring?
            var nonEmptyCount = 0

            forEachLine(in: page) { rawLine in
                let trimmed = trimHorizontalWhitespace(rawLine)
                guard !trimmed.isEmpty else { return }
                nonEmptyCount += 1
                if firstTwo.count < 2 {
                    firstTwo.append(trimmed)
                }
                lastTwo0 = lastTwo1
                lastTwo1 = trimmed
            }
            guard nonEmptyCount >= 3 else { continue }

            var seenThisPage = Set<String>()
            func record(_ candidate: Substring) {
                guard let normalized = normalizeForComparison(candidate),
                      normalized.count >= 2,
                      seenThisPage.insert(normalized).inserted else { return }
                lineCounts[normalized, default: 0] += 1
            }

            for line in firstTwo { record(line) }
            if let l0 = lastTwo0 { record(l0) }
            if let l1 = lastTwo1 { record(l1) }
        }

        let threshold = max(3, pages.count / 2)
        return Set(lineCounts.filter { $0.value >= threshold }.keys)
    }

    /// Strips digits and collapses whitespace so "Page 1" and "Page 247" produce the same key.
    /// Returns nil early without allocating when the normalized length would exceed `maxBytes`.
    nonisolated private static func normalizeForComparison(_ line: Substring, maxBytes: Int = .max) -> String? {
        // First pass: check if normalized UTF-8 byte length exceeds `maxBytes`
        // without allocating a String (bails out after ~maxBytes on prose lines).
        if maxBytes != .max {
            var normBytes = 0
            var pendingSpace = false
            var hasContent = false
            for scalar in line.unicodeScalars {
                let v = scalar.value
                if v < 0x80 {
                    if v >= 0x30 && v <= 0x39 { continue }
                    if v == 0x20 || v == 0x09 {
                        if hasContent { pendingSpace = true }
                        continue
                    }
                    if pendingSpace { normBytes += 1; pendingSpace = false }
                    normBytes += 1
                    hasContent = true
                } else {
                    if CharacterSet.decimalDigits.contains(scalar) { continue }
                    if CharacterSet.whitespaces.contains(scalar) {
                        if hasContent { pendingSpace = true }
                        continue
                    }
                    if pendingSpace { normBytes += 1; pendingSpace = false }
                    normBytes += scalar.utf8.count
                    hasContent = true
                }
                if normBytes > maxBytes { return nil }
            }
        }

        var result = String()
        result.reserveCapacity(min(line.utf8.count, maxBytes == .max ? line.utf8.count : maxBytes))
        var pendingSpace = false
        var hasContent = false

        for scalar in line.unicodeScalars {
            let v = scalar.value
            if v < 0x80 {
                if v >= 0x30 && v <= 0x39 { continue } // ASCII digit
                if v == 0x20 || v == 0x09 {
                    if hasContent { pendingSpace = true }
                    continue
                }
            } else {
                if CharacterSet.decimalDigits.contains(scalar) { continue }
                if CharacterSet.whitespaces.contains(scalar) {
                    if hasContent { pendingSpace = true }
                    continue
                }
            }
            if pendingSpace {
                result.append(" ")
                pendingSpace = false
            }
            result.unicodeScalars.append(scalar)
            hasContent = true
        }
        return result
    }

    // MARK: - Per-page cleaning

    nonisolated private static func cleanPage(
        _ text: String,
        repeatedPatterns: Set<String>,
        maxRepeatedBytes: Int = .max,
        pageIndex: Int?,
        preserveOffsets: Bool = false
    ) -> (cleaned: String, removedCount: Int) {
        var output = String()
        output.reserveCapacity(text.utf8.count)
        var removedCount = 0
        var hasEmittedLine = false
        let hasRepeatedPatterns = !repeatedPatterns.isEmpty

        forEachLine(in: text) { line in
            let trimmed = trimHorizontalWhitespace(line)

            // Preserve blank lines (paragraph breaks)
            if trimmed.isEmpty {
                if hasEmittedLine { output.append("\n") }
                output.append(contentsOf: line)
                hasEmittedLine = true
                return
            }

            // Boilerplate (page numbers, TOC leaders, ISBNs, notices) is
            // short. A line this long is prose — keep it without pattern
            // checks. This also bounds the regex engine's quadratic worst
            // case on a crafted multi-megabyte single line.
            if trimmed.utf8.count > maxPatternCheckLength && trimmed.count > maxPatternCheckLength {
                if hasEmittedLine { output.append("\n") }
                output.append(contentsOf: line)
                hasEmittedLine = true
                return
            }

            func remove(_ reason: RemovalReason) {
                removedCount += 1
                if let pageIndex {
                    logger.debug("  [page \(pageIndex)] \(reason.rawValue): \"\(trimmed)\"")
                } else {
                    logger.debug("  \(reason.rawValue): \"\(trimmed)\"")
                }
                // EPUB anchors refer to UTF-16 offsets in extracted text.
                // Blank removed lines without shifting those positions.
                if preserveOffsets {
                    if hasEmittedLine { output.append("\n") }
                    output.append(String(repeating: " ", count: line.utf16.count))
                    hasEmittedLine = true
                }
            }

            // 1. Repeated header/footer patterns
            if hasRepeatedPatterns,
               let normalized = normalizeForComparison(trimmed, maxBytes: maxRepeatedBytes),
               repeatedPatterns.contains(normalized) {
                remove(.repeatedHeader); return
            }

            // 2. Standalone page numbers: "42", "- 3 -", "[ 15 ]"
            if isStandalonePageNumber(trimmed) { remove(.pageNumber); return }

            // 3. "Page X of Y" patterns
            if isPageOfPattern(trimmed) { remove(.pageOfPattern); return }

            // 4. TOC leader lines: "Chapter 1 ......... 15"
            if isTOCLeaderLine(trimmed) { remove(.tocLeader); return }

            // 5. ISBN lines
            if isISBN(trimmed) { remove(.isbn); return }

            // 6. Copyright notices
            if isCopyrightNotice(trimmed) { remove(.copyright); return }

            // 7. Navigation boilerplate
            if isNavigationText(trimmed) { remove(.navigation); return }

            // 8. Publisher boilerplate
            if isPublisherBoilerplate(trimmed) { remove(.publisher); return }

            // 9. Tabular data — lines dominated by numbers/symbols from extracted tables/charts
            if isTabularDataLine(trimmed) { remove(.tabularData); return }

            if hasEmittedLine { output.append("\n") }
            output.append(contentsOf: line)
            hasEmittedLine = true
        }

        return (output, removedCount)
    }

    // MARK: - Line and whitespace helpers

    /// Iterates lines matching `String.components(separatedBy: .newlines)` without
    /// bridging to Foundation or allocating a `[String]` array.
    @inline(__always)
    nonisolated private static func forEachLine(in text: String, _ body: (Substring) -> Void) {
        let utf8 = text.utf8
        var lineStart = utf8.startIndex
        var i = lineStart
        let end = utf8.endIndex

        while i < end {
            let b = utf8[i]
            if b < 0x80 {
                if b == 0x0A || b == 0x0D || b == 0x0B || b == 0x0C {
                    body(text[lineStart..<i])
                    utf8.formIndex(after: &i)
                    lineStart = i
                } else {
                    utf8.formIndex(after: &i)
                }
            } else if b == 0xC2 {
                let next = utf8.index(after: i)
                if next < end && utf8[next] == 0x85 {
                    body(text[lineStart..<i])
                    i = utf8.index(after: next)
                    lineStart = i
                } else {
                    utf8.formIndex(after: &i)
                }
            } else if b == 0xE2 {
                let p1 = utf8.index(after: i)
                if p1 < end && utf8[p1] == 0x80 {
                    let p2 = utf8.index(after: p1)
                    if p2 < end && (utf8[p2] == 0xA8 || utf8[p2] == 0xA9) {
                        body(text[lineStart..<i])
                        i = utf8.index(after: p2)
                        lineStart = i
                        continue
                    }
                }
                utf8.formIndex(after: &i)
            } else {
                utf8.formIndex(after: &i)
            }
        }
        body(text[lineStart..<end])
    }

    /// Trims leading and trailing `CharacterSet.whitespaces` without allocating.
    @inline(__always)
    nonisolated private static func trimHorizontalWhitespace(_ line: Substring) -> Substring {
        let scalars = line.unicodeScalars
        var start = scalars.startIndex
        var end = scalars.endIndex
        while start < end, isHorizontalWhitespace(scalars[start]) {
            scalars.formIndex(after: &start)
        }
        while end > start {
            let prev = scalars.index(before: end)
            if isHorizontalWhitespace(scalars[prev]) {
                end = prev
            } else {
                break
            }
        }
        return line[start..<end]
    }

    @inline(__always)
    nonisolated private static func isHorizontalWhitespace(_ scalar: Unicode.Scalar) -> Bool {
        let v = scalar.value
        if v < 0x80 { return v == 0x20 || v == 0x09 }
        return CharacterSet.whitespaces.contains(scalar)
    }

    // MARK: - Cached regex patterns

    /// Longest line the pattern matchers will inspect; longer lines are prose.
    nonisolated private static let maxPatternCheckLength = 2048

    nonisolated private static let pageOfRegexes: [NSRegularExpression] = [
        #"^[Pp]age\s+\d+(\s+(of|/)\s+\d+)?$"#,
        #"^[Pp]\.\s*\d+$"#,
        #"^\d+\s*/\s*\d+$"#,
        #"^-\s*\d+\s*-$"#
    ].map { try! NSRegularExpression(pattern: $0) }

    nonisolated private static let tocLeaderRegex =
        try! NSRegularExpression(pattern: #"\.{3,}\s*\d+\s*$"#)

    // The bounded prefix and mandatory digit break the class overlap the old
    // `[\s:\-]*[\d\-]{10,}` had (both classes matched '-'), whose ambiguity
    // made the engine backtrack quadratically on long hyphen runs.
    nonisolated private static let isbnRegex =
        try! NSRegularExpression(pattern: #"ISBN[\s:-]{0,5}\d[\d-]{9,}"#, options: .caseInsensitive)

    nonisolated private static let firstEditionRegex =
        try! NSRegularExpression(pattern: #"^first\s+(edition|printing)"#, options: .caseInsensitive)

    nonisolated private static let navPhrases: Set<String> = [
        "next", "previous", "prev", "back", "forward",
        "next chapter", "previous chapter",
        "next page", "previous page",
        "back to top", "return to top",
        "continue reading", "skip to content",
        "table of contents"
    ]

    /// Longest byte length of any entry in `navPhrases` ("table of contents").
    nonisolated private static let maxNavPhraseBytes = 17

    // MARK: - Pattern matchers

    /// Lines that are just a number, optionally wrapped in dashes, brackets, or parens.
    nonisolated private static func isStandalonePageNumber(_ line: Substring) -> Bool {
        let utf8 = line.utf8
        var start = utf8.startIndex
        var end = utf8.endIndex
        @inline(__always)
        func isWrapper(_ b: UInt8) -> Bool {
            b == 0x20 || b == 0x2D || b == 0x5B || b == 0x5D || b == 0x28 || b == 0x29 // space - [ ] ( )
        }
        while start < end && isWrapper(utf8[start]) {
            utf8.formIndex(after: &start)
        }
        while end > start {
            let prev = utf8.index(before: end)
            if isWrapper(utf8[prev]) {
                end = prev
            } else {
                break
            }
        }
        guard start < end else { return false }

        // Fast ASCII path
        var count = 0
        var idx = start
        var isASCII = true
        while idx < end {
            let b = utf8[idx]
            if b >= 0x80 {
                isASCII = false
                break
            }
            guard b >= 0x30 && b <= 0x39 else { return false }
            count += 1
            if count > 5 { return false }
            utf8.formIndex(after: &idx)
        }
        if isASCII { return count > 0 }

        let stripped = line[start..<end]
        return stripped.count <= 5 && stripped.allSatisfy(\.isNumber)
    }

    /// "Page 3 of 100", "page 3", "p. 42", "3 / 100", "- 3 -"
    nonisolated private static func isPageOfPattern(_ line: Substring) -> Bool {
        guard let first = line.utf8.first else { return false }
        let candidateRegexes: Range<Int>
        switch first {
        case UInt8(ascii: "P"), UInt8(ascii: "p"):
            // Must be followed by 'a' ("page") or '.' ("p.")
            let secondIdx = line.utf8.index(after: line.utf8.startIndex)
            guard secondIdx < line.utf8.endIndex else { return false }
            let second = line.utf8[secondIdx]
            if second == UInt8(ascii: "a") {
                candidateRegexes = 0..<1
            } else if second == UInt8(ascii: ".") {
                candidateRegexes = 1..<2
            } else {
                return false
            }
        case UInt8(ascii: "0")...UInt8(ascii: "9"), 0x80...0xFF:
            guard line.utf8.contains(UInt8(ascii: "/")) else { return false }
            candidateRegexes = 2..<3
        case UInt8(ascii: "-"):
            guard line.utf8.last == UInt8(ascii: "-") else { return false }
            candidateRegexes = 3..<4
        default:
            return false
        }
        let str = String(line)
        let range = NSRange(str.startIndex..., in: str)
        for idx in candidateRegexes {
            if pageOfRegexes[idx].firstMatch(in: str, range: range) != nil {
                return true
            }
        }
        return false
    }

    /// "Chapter 1 ......... 15" — lines with dot leaders ending in a number.
    nonisolated private static func isTOCLeaderLine(_ line: Substring) -> Bool {
        // Must end in a digit (trimmed line has no trailing horizontal whitespace)
        // and contain at least three consecutive ASCII periods "...".
        guard let last = line.utf8.last,
              (last >= 0x30 && last <= 0x39) || last >= 0x80 else {
            return false
        }
        var dots = 0
        var hasTripleDot = false
        for byte in line.utf8 {
            if byte == 0x2E {
                dots += 1
                if dots >= 3 {
                    hasTripleDot = true
                    break
                }
            } else {
                dots = 0
            }
        }
        guard hasTripleDot else { return false }
        let str = String(line)
        let range = NSRange(str.startIndex..., in: str)
        return tocLeaderRegex.firstMatch(in: str, range: range) != nil
    }

    /// "ISBN 978-0-123456-78-9", "ISBN-13: ..."
    nonisolated private static func isISBN(_ line: Substring) -> Bool {
        guard containsASCIICaseInsensitive(line, needle: [0x69, 0x73, 0x62, 0x6E]) else { // "isbn"
            return false
        }
        let str = String(line)
        let range = NSRange(str.startIndex..., in: str)
        return isbnRegex.firstMatch(in: str, range: range) != nil
    }

    /// Lines starting with © or "Copyright", or containing "All rights reserved".
    nonisolated private static func isCopyrightNotice(_ line: Substring) -> Bool {
        let utf8 = line.utf8
        guard let first = utf8.first else { return false }
        if first == 0xC2 {
            // © is UTF-8 0xC2 0xA9
            let second = utf8.index(after: utf8.startIndex)
            if second < utf8.endIndex && utf8[second] == 0xA9 { return true }
        } else if first == UInt8(ascii: "c") || first == UInt8(ascii: "C") {
            if hasASCIICaseInsensitivePrefix(line, prefix: [0x63, 0x6F, 0x70, 0x79, 0x72, 0x69, 0x67, 0x68, 0x74]) { // "copyright"
                return true
            }
        }
        // "all rights reserved" (19 bytes)
        if utf8.count >= 19,
           containsASCIICaseInsensitive(
               line,
               needle: [
                   0x61, 0x6C, 0x6C, 0x20, 0x72, 0x69, 0x67, 0x68, 0x74, 0x73,
                   0x20, 0x72, 0x65, 0x73, 0x65, 0x72, 0x76, 0x65, 0x64
               ]
           ) {
            return true
        }
        return false
    }

    /// Short navigation strings that appear as standalone lines.
    nonisolated private static func isNavigationText(_ line: Substring) -> Bool {
        guard line.utf8.count <= maxNavPhraseBytes else { return false }
        return navPhrases.contains(line.lowercased())
    }

    /// Lines that look like table/chart data extracted from PDFs:
    /// sequences of numbers, currency symbols, percentages, and separators
    /// with very little readable prose.  Example: "12.5  34  67.8  90.1"
    nonisolated private static func isTabularDataLine(_ line: Substring) -> Bool {
        // Single-pass UTF-8 / Unicode scalar token scanner: avoids grapheme
        // breaking even on prose containing curly quotes, em-dashes, etc.
        var tokenCount = 0
        var numericCount = 0

        let utf8 = line.utf8
        let scalars = line.unicodeScalars
        var i = utf8.startIndex
        let end = utf8.endIndex

        while i < end {
            // Skip whitespace
            let b = utf8[i]
            if b < 0x80 {
                if b == 0x20 || (b >= 0x09 && b <= 0x0D) {
                    utf8.formIndex(after: &i)
                    continue
                }
            } else {
                let s = scalars[i]
                if s.properties.isWhitespace {
                    i = scalars.index(after: i)
                    continue
                }
            }

            // Scan one token
            tokenCount += 1
            var hasNonFormatting = false
            var isNumericToken = true

            while i < end {
                let c = utf8[i]
                if c < 0x80 {
                    if c == 0x20 || (c >= 0x09 && c <= 0x0D) { break }
                    if isNumericToken {
                        if isNumericFormattingASCII(c) {
                            // Skip formatting character: $ % , ( ) + -
                        } else {
                            hasNonFormatting = true
                            if !((c >= 0x30 && c <= 0x39) || c == 0x2E) { // 0-9 or .
                                isNumericToken = false
                            }
                        }
                    }
                    utf8.formIndex(after: &i)
                } else {
                    let s = scalars[i]
                    if s.properties.isWhitespace { break }
                    if isNumericToken {
                        hasNonFormatting = true
                        if s.properties.numericType == nil {
                            isNumericToken = false
                        }
                    }
                    i = scalars.index(after: i)
                }
            }
            if hasNonFormatting && isNumericToken {
                numericCount += 1
            }
        }

        guard tokenCount >= 3 else { return false }
        // If ≥ 60% of tokens are numeric, treat the line as tabular data.
        return Double(numericCount) / Double(tokenCount) >= 0.6
    }

    @inline(__always)
    nonisolated private static func isNumericFormattingASCII(_ b: UInt8) -> Bool {
        // "$%,()+-"
        b == 0x24 || b == 0x25 || b == 0x2C || b == 0x28 || b == 0x29 || b == 0x2B || b == 0x2D
    }

    /// "Printed in...", "Published by...", "First edition..."
    nonisolated private static func isPublisherBoilerplate(_ line: Substring) -> Bool {
        guard let first = line.utf8.first else { return false }
        switch first {
        case UInt8(ascii: "P"), UInt8(ascii: "p"):
            if hasASCIICaseInsensitivePrefix(line, prefix: [0x70, 0x72, 0x69, 0x6E, 0x74, 0x65, 0x64, 0x20, 0x69, 0x6E]) { // "printed in"
                return true
            }
            if hasASCIICaseInsensitivePrefix(line, prefix: [0x70, 0x75, 0x62, 0x6C, 0x69, 0x73, 0x68, 0x65, 0x64, 0x20, 0x62, 0x79]) { // "published by"
                return true
            }
            return false
        case UInt8(ascii: "F"), UInt8(ascii: "f"):
            guard hasASCIICaseInsensitivePrefix(line, prefix: [0x66, 0x69, 0x72, 0x73, 0x74]) else { // "first"
                return false
            }
            if hasASCIICaseInsensitivePrefix(
                line,
                prefix: [0x66, 0x69, 0x72, 0x73, 0x74, 0x20, 0x70, 0x75, 0x62, 0x6C, 0x69, 0x73, 0x68, 0x65, 0x64] // "first published"
            ) {
                return true
            }
            let lower = line.lowercased()
            let range = NSRange(lower.startIndex..., in: lower)
            return firstEditionRegex.firstMatch(in: lower, range: range) != nil
        default:
            return false
        }
    }

    // MARK: - ASCII case-insensitive helpers

    @inline(__always)
    nonisolated private static func asciiLower(_ b: UInt8) -> UInt8 {
        (b >= 0x41 && b <= 0x5A) ? (b | 0x20) : b
    }

    /// Checks whether `text` starts with lowercase ASCII `prefix`, case-insensitively.
    @inline(__always)
    nonisolated private static func hasASCIICaseInsensitivePrefix(_ text: Substring, prefix: [UInt8]) -> Bool {
        let utf8 = text.utf8
        guard utf8.count >= prefix.count else { return false }
        var idx = utf8.startIndex
        for p in prefix {
            if asciiLower(utf8[idx]) != p { return false }
            utf8.formIndex(after: &idx)
        }
        return true
    }

    /// Checks whether `text` contains lowercase ASCII `needle`, case-insensitively.
    @inline(__always)
    nonisolated private static func containsASCIICaseInsensitive(_ text: Substring, needle: [UInt8]) -> Bool {
        let m = needle.count
        guard m > 0 else { return false }
        let firstLower = needle[0]
        let firstUpper = firstLower &- 0x20
        if let found = text.utf8.withContiguousStorageIfAvailable({ hay -> Bool in
            let n = hay.count
            guard n >= m else { return false }
            let limit = n - m
            var i = 0
            while i <= limit {
                let b = hay[i]
                if b == firstLower || b == firstUpper {
                    var j = 1
                    while j < m && asciiLower(hay[i + j]) == needle[j] {
                        j += 1
                    }
                    if j == m { return true }
                }
                i += 1
            }
            return false
        }) {
            return found
        }
        let utf8 = text.utf8
        guard utf8.count >= m else { return false }
        var idx = utf8.startIndex
        let lastStart = utf8.index(utf8.endIndex, offsetBy: -m)
        while idx <= lastStart {
            if asciiLower(utf8[idx]) == firstLower {
                var j = utf8.index(after: idx)
                var k = 1
                var matched = true
                while k < m {
                    if asciiLower(utf8[j]) != needle[k] {
                        matched = false
                        break
                    }
                    utf8.formIndex(after: &j)
                    k += 1
                }
                if matched { return true }
            }
            utf8.formIndex(after: &idx)
        }
        return false
    }
}
