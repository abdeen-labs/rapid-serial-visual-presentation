import Foundation

/// Plain text plus positions captured before markup and boilerplate disappear.
/// Positions are UTF-16 offsets, matching Foundation's text ranges.
struct EPUBContent {
    var text = ""
    var anchors: [String: Int] = [:]
    /// Each heading's text, where it starts, and its level (1 for `<h1>`).
    var headings: [(title: String, offset: Int, level: Int)] = []
    /// Where block elements (paragraphs, headings, list items) open or close,
    /// ascending. Words on either side of one never join as a number unit.
    var blockBreaks: [Int] = []
    /// Where table cells end, and tables open and close, ascending; only
    /// for a parse whose options read tables.
    var cellEnds: [Int] = []
    var tableStarts: [Int] = []
    var tableEnds: [Int] = []

    nonisolated init() {}

    /// What a parse reads. An EPUB's options are the default; a web page
    /// skips more of its chrome and reads its tables.
    nonisolated struct Options: Sendable {
        var skippedTags: Set<String>
        var blockTags: Set<String>
        /// Elements that separate words without ending a block.
        var spaceTags: Set<String> = []
        var readsTables = false

        static let epub = Options(skippedTags: EPUBContent.skippedTags, blockTags: EPUBContent.blockTags)
    }

    nonisolated private static let blockTags: Set<String> = [
        "p", "div", "br", "h1", "h2", "h3", "h4", "h5", "h6",
        "li", "blockquote", "section", "article"
    ]
    nonisolated private static let skippedTags: Set<String> = ["head", "script", "style", "table", "nav"]

    /// Tolerates the imperfect XHTML accepted by the existing importer, while
    /// handling quoted `>` characters, comments, entities, and inline titles.
    /// The bytes are read in the encoding the document declares, if any.
    /// With `removingGutenbergBoilerplate`, Project Gutenberg's header and
    /// footer elements (``GutenbergBoilerplate``) are blanked when their
    /// text mentions it, along with the anchors and headings inside them;
    /// one left unclosed stays.
    nonisolated static func parse(
        _ data: Data, options: Options = .epub, removingGutenbergBoilerplate: Bool = false
    ) -> EPUBContent {
        let html = TextDecoding.decodeMarkup(data)
        let utf8 = html.utf8
        let htmlEnd = utf8.endIndex

        var result = EPUBContent()
        result.text.reserveCapacity(utf8.count / 2 + 16)
        var length = 0 // UTF-16 offset in result.text
        var cursor = utf8.startIndex
        var searchPos = utf8.startIndex
        var skipped: [String] = []
        var heading: (tag: String, offset: Int, textStart: String.Index)?
        var boilerplate: (tag: String, depth: Int, start: Int, anchors: [String], firstHeading: Int)?
        var boilerplateRegions: [(range: NSRange, anchors: [String], headings: Range<Int>)] = []
        var inCell = false

        @inline(__always)
        func append(_ piece: String) {
            result.text.append(piece)
            length += piece.utf16.count
        }

        @inline(__always)
        func appendSlice(_ slice: Substring) {
            result.text.append(contentsOf: slice)
            length += slice.utf16.count
        }

        @inline(__always)
        func appendText(until end: String.Index) {
            guard skipped.isEmpty, end > cursor else { return }
            let slice = html[cursor..<end]
            if slice.utf8.contains(UInt8(ascii: "&")) {
                append(EPUBTextExtractor.resolveHTMLEntities(slice))
            } else {
                appendSlice(slice)
            }
        }

        while searchPos < htmlEnd {
            // Find next '<' (0x3C)
            guard let lt = utf8[searchPos..<htmlEnd].firstIndex(of: 0x3C) else { break }
            let afterLT = utf8.index(after: lt)
            guard afterLT < htmlEnd else { break }

            // Check for HTML comment: <!-- ... -->
            if utf8[afterLT] == 0x21 { // '!'
                let p1 = utf8.index(after: afterLT)
                if p1 < htmlEnd && utf8[p1] == 0x2D { // '-'
                    let p2 = utf8.index(after: p1)
                    if p2 < htmlEnd && utf8[p2] == 0x2D { // '-'
                        if let commentEnd = findCommentEnd(in: utf8, from: utf8.index(after: p2)) {
                            appendText(until: lt)
                            cursor = commentEnd
                            searchPos = commentEnd
                            continue
                        }
                    }
                }
            }

            // Scan tag matching `<(?:"[^"]*"|'[^']*'|[^'">])*>`
            guard let gt = findTagEnd(in: utf8, from: afterLT) else {
                searchPos = afterLT
                continue
            }

            appendText(until: lt)
            let afterGT = utf8.index(after: gt)
            cursor = afterGT
            searchPos = afterGT

            // Skip declarations (`<!...>`) and processing instructions (`<?...>`)
            let firstByte = utf8[afterLT]
            if firstByte == 0x21 || firstByte == 0x3F { continue }

            // Trim whitespace on the tag interior
            let body = trimWhitespace(html[afterLT..<gt])
            let bodyUTF8 = body.utf8
            let closing = bodyUTF8.first == 0x2F // '/'
            let selfClosing = bodyUTF8.last == 0x2F // '/'
            let name = extractTagName(from: body)

            if removingGutenbergBoilerplate {
                if var region = boilerplate {
                    if name == region.tag, !selfClosing { region.depth += closing ? -1 : 1 }
                    if region.depth == 0 {
                        boilerplateRegions.append((
                            NSRange(location: region.start, length: length - region.start),
                            region.anchors, region.firstHeading..<result.headings.count
                        ))
                        boilerplate = nil
                    } else {
                        boilerplate = region
                    }
                } else if !closing, !selfClosing, skipped.isEmpty, isGutenbergBoilerplate(body) {
                    boilerplate = (name, 1, length, [], result.headings.count)
                }
            }

            if !skipped.isEmpty {
                if closing, skipped.last == name { skipped.removeLast() }
                else if !closing, options.skippedTags.contains(name), !selfClosing { skipped.append(name) }
                continue
            }
            if !closing, options.skippedTags.contains(name) {
                if !selfClosing { skipped.append(name) }
                continue
            }
            if closing, let active = heading, active.tag == name {
                let title = result.text[active.textStart...]
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if !title.isEmpty {
                    let level = active.tag.utf8.last.map { Int($0 - 0x30) } ?? 1
                    result.headings.append((title, active.offset, level))
                }
                heading = nil
            }
            if options.readsTables, (name == "td" || name == "th" || name == "tr" || name == "table") {
                if inCell { result.cellEnds.append(length) }
                inCell = !closing && (name == "td" || name == "th")
                if name == "table" {
                    if closing { result.tableEnds.append(length) } else { result.tableStarts.append(length) }
                }
            }
            if options.blockTags.contains(name) {
                result.blockBreaks.append(length)
                append(" ")
            } else if options.spaceTags.contains(name) {
                append(" ")
            }
            guard !closing else { continue }

            // Only scan attributes when the tag actually contains '=' (0x3D)
            if bodyUTF8.contains(0x3D) {
                let isAnchorTag = name == "a"
                forEachAttribute(in: body) { key, rawValue in
                    guard isAnchorAttribute(key, isAnchorTag: isAnchorTag) else { return true }
                    let value = rawValue.utf8.contains(0x26)
                        ? EPUBTextExtractor.resolveHTMLEntities(rawValue)
                        : String(rawValue)
                    if !value.isEmpty, result.anchors[value] == nil {
                        result.anchors[value] = length
                        boilerplate?.anchors.append(value)
                    }
                    return true
                }
            }

            if isHeadingTagName(name) {
                heading = (name, length, result.text.endIndex)
            }
        }

        appendText(until: htmlEnd)
        for region in boilerplateRegions.reversed()
        where GutenbergBoilerplate.mentionsGutenberg((result.text as NSString).substring(with: region.range)) {
            result.blank(region.range, anchors: region.anchors, headings: region.headings)
        }
        return result
    }

    /// Finds the index immediately after `-->` starting at `start`, or nil if unclosed.
    @inline(__always)
    nonisolated private static func findCommentEnd(
        in utf8: String.UTF8View,
        from start: String.Index
    ) -> String.Index? {
        var i = start
        let end = utf8.endIndex
        while let dash = utf8[i..<end].firstIndex(of: 0x2D) { // '-'
            let p1 = utf8.index(after: dash)
            guard p1 < end else { return nil }
            if utf8[p1] == 0x2D {
                let p2 = utf8.index(after: p1)
                guard p2 < end else { return nil }
                if utf8[p2] == 0x3E { // '>'
                    return utf8.index(after: p2)
                }
            }
            i = p1
        }
        return nil
    }

    /// Finds the closing `>` of a tag matching `<(?:"[^"]*"|'[^']*'|[^'">])*>`.
    /// Returns the index of `>`, or nil if unclosed.
    @inline(__always)
    nonisolated private static func findTagEnd(
        in utf8: String.UTF8View,
        from start: String.Index
    ) -> String.Index? {
        var i = start
        let end = utf8.endIndex
        while i < end {
            let b = utf8[i]
            if b == 0x3E { return i } // '>'
            if b == 0x22 || b == 0x27 { // '"' or '\''
                let quote = b
                utf8.formIndex(after: &i)
                guard let close = utf8[i..<end].firstIndex(of: quote) else { return nil }
                i = utf8.index(after: close)
                continue
            }
            utf8.formIndex(after: &i)
        }
        return nil
    }

    @inline(__always)
    nonisolated private static func isASCIIWhitespace(_ b: UInt8) -> Bool {
        b == 0x20 || b == 0x09 || b == 0x0A || b == 0x0D || b == 0x0C
    }

    @inline(__always)
    nonisolated private static func trimWhitespace(_ slice: Substring) -> Substring {
        let utf8 = slice.utf8
        var start = utf8.startIndex
        var end = utf8.endIndex
        while start < end {
            let b = utf8[start]
            if b < 0x80 {
                if isASCIIWhitespace(b) {
                    utf8.formIndex(after: &start)
                    continue
                }
                break
            }
            if slice.unicodeScalars[start].properties.isWhitespace {
                start = slice.unicodeScalars.index(after: start)
            } else {
                break
            }
        }
        while end > start {
            let prev = utf8.index(before: end)
            let b = utf8[prev]
            if b < 0x80 {
                if isASCIIWhitespace(b) {
                    end = prev
                    continue
                }
                break
            }
            let prevScalar = slice.unicodeScalars.index(before: end)
            if slice.unicodeScalars[prevScalar].properties.isWhitespace {
                end = prevScalar
            } else {
                break
            }
        }
        return slice[start..<end]
    }

    /// Extracts the lowercased tag name from a trimmed tag body (matching the
    /// original `trimming("/")` then splitting at whitespace or `/`).
    nonisolated private static func extractTagName(from body: Substring) -> String {
        let utf8 = body.utf8
        var start = utf8.startIndex
        let end = utf8.endIndex
        while start < end {
            let b = utf8[start]
            if b == 0x2F || (b < 0x80 && isASCIIWhitespace(b)) { // '/' or ASCII whitespace (e.g. `</ table>`)
                utf8.formIndex(after: &start)
            } else if b >= 0x80 && body.unicodeScalars[start].properties.isWhitespace {
                start = body.unicodeScalars.index(after: start)
            } else {
                break
            }
        }
        var nameEnd = start
        var isAllASCII = true
        var needsLower = false
        while nameEnd < end {
            let b = utf8[nameEnd]
            if b < 0x80 {
                if b == 0x2F || isASCIIWhitespace(b) { break }
                if b >= 0x41 && b <= 0x5A { needsLower = true }
                utf8.formIndex(after: &nameEnd)
            } else {
                isAllASCII = false
                if body.unicodeScalars[nameEnd].properties.isWhitespace { break }
                nameEnd = body.unicodeScalars.index(after: nameEnd)
            }
        }
        guard start < nameEnd else { return "" }
        if !isAllASCII {
            return body[start..<nameEnd].lowercased()
        }
        if !needsLower {
            return String(body[start..<nameEnd])
        }
        let len = utf8.distance(from: start, to: nameEnd)
        return String(unsafeUninitializedCapacity: len) { buf in
            var dst = 0
            var idx = start
            while idx < nameEnd {
                let b = utf8[idx]
                buf[dst] = (b >= 0x41 && b <= 0x5A) ? (b | 0x20) : b
                dst += 1
                utf8.formIndex(after: &idx)
            }
            return dst
        }
    }

    @inline(__always)
    nonisolated private static func isHeadingTagName(_ name: String) -> Bool {
        let utf8 = name.utf8
        guard utf8.count == 2 else { return false }
        var it = utf8.makeIterator()
        guard it.next() == 0x68, let d = it.next() else { return false } // 'h'
        return d >= 0x31 && d <= 0x36 // '1'...'6'
    }

    @inline(__always)
    nonisolated private static func isAttributeKeyByte(_ b: UInt8) -> Bool {
        (b >= 0x61 && b <= 0x7A) // a-z
            || (b >= 0x41 && b <= 0x5A) // A-Z
            || (b >= 0x30 && b <= 0x39) // 0-9
            || b == 0x5F || b == 0x3A || b == 0x2D // _ : -
    }

    /// Scans `([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')` attributes directly on UTF-8.
    /// Return `false` from `body` to stop early.
    nonisolated private static func forEachAttribute(
        in tagBody: Substring,
        _ handler: (_ key: Substring, _ value: Substring) -> Bool
    ) {
        let utf8 = tagBody.utf8
        var i = utf8.startIndex
        let end = utf8.endIndex

        while i < end {
            // Find next '='
            guard let eq = utf8[i..<end].firstIndex(of: 0x3D) else { break }

            // Walk backwards from '=' over optional whitespace to find key end
            var keyEnd = eq
            while keyEnd > i {
                let prev = utf8.index(before: keyEnd)
                if isASCIIWhitespace(utf8[prev]) {
                    keyEnd = prev
                } else {
                    break
                }
            }
            var keyStart = keyEnd
            while keyStart > i {
                let prev = utf8.index(before: keyStart)
                if isAttributeKeyByte(utf8[prev]) {
                    keyStart = prev
                } else {
                    break
                }
            }

            // Walk forwards from '=' over optional whitespace to find opening quote
            var valPos = utf8.index(after: eq)
            while valPos < end && isASCIIWhitespace(utf8[valPos]) {
                utf8.formIndex(after: &valPos)
            }
            guard valPos < end else { break }
            let quote = utf8[valPos]
            guard quote == 0x22 || quote == 0x27 else {
                i = valPos
                continue
            }
            let valStart = utf8.index(after: valPos)
            guard let valEnd = utf8[valStart..<end].firstIndex(of: quote) else { break }
            i = utf8.index(after: valEnd)

            if keyStart < keyEnd {
                if !handler(tagBody[keyStart..<keyEnd], tagBody[valStart..<valEnd]) {
                    return
                }
            }
        }
    }

    @inline(__always)
    nonisolated private static func equalsASCIICaseInsensitive(_ s: Substring, _ target: [UInt8]) -> Bool {
        let utf8 = s.utf8
        guard utf8.count == target.count else { return false }
        var idx = utf8.startIndex
        for t in target {
            let b = utf8[idx]
            let lower = (b >= 0x41 && b <= 0x5A) ? (b | 0x20) : b
            if lower != t { return false }
            utf8.formIndex(after: &idx)
        }
        return true
    }

    @inline(__always)
    nonisolated private static func isAnchorAttribute(_ key: Substring, isAnchorTag: Bool) -> Bool {
        switch key.utf8.count {
        case 2:
            return equalsASCIICaseInsensitive(key, [0x69, 0x64]) // "id"
        case 4:
            return isAnchorTag && equalsASCIICaseInsensitive(key, [0x6E, 0x61, 0x6D, 0x65]) // "name"
        case 6:
            return equalsASCIICaseInsensitive(key, [0x78, 0x6D, 0x6C, 0x3A, 0x69, 0x64]) // "xml:id"
        default:
            return false
        }
    }

    /// Whether a start tag's id or class marks Project Gutenberg's header
    /// or footer.
    nonisolated private static func isGutenbergBoilerplate(_ body: Substring) -> Bool {
        // Fast UTF-8 case-insensitive check for "pg" before scanning attributes.
        let utf8 = body.utf8
        guard utf8.count >= 2 else { return false }
        var hasPG = false
        var idx = utf8.startIndex
        let lastStart = utf8.index(before: utf8.endIndex)
        while idx < lastStart {
            let b = utf8[idx]
            if b == 0x70 || b == 0x50 { // 'p' or 'P'
                let next = utf8.index(after: idx)
                let nb = utf8[next]
                if nb == 0x67 || nb == 0x47 { // 'g' or 'G'
                    hasPG = true
                    break
                }
            }
            utf8.formIndex(after: &idx)
        }
        guard hasPG else { return false }

        var found = false
        forEachAttribute(in: body) { key, value in
            if equalsASCIICaseInsensitive(key, [0x69, 0x64]) { // "id"
                if GutenbergBoilerplate.isBoilerplate(id: String(value)) {
                    found = true
                    return false
                }
            } else if equalsASCIICaseInsensitive(key, [0x63, 0x6C, 0x61, 0x73, 0x73]) { // "class"
                if GutenbergBoilerplate.isBoilerplate(classList: String(value)) {
                    found = true
                    return false
                }
            }
            return true
        }
        return found
    }

    /// Replaces the text in `range` with spaces, keeping line breaks, so
    /// every offset still holds and no word is left there. Drops the
    /// anchors and headings inside it: by name and index when given, or
    /// else by offset.
    nonisolated mutating func blank(_ range: NSRange, anchors names: [String]? = nil, headings indices: Range<Int>? = nil) {
        let current = text as NSString
        let range = NSIntersectionRange(range, NSRange(location: 0, length: current.length))
        guard range.length > 0 else { return }
        var units = [unichar](repeating: 0, count: range.length)
        current.getCharacters(&units, range: range)
        for i in units.indices where units[i] != 0x0A { units[i] = 0x20 }
        text = current.replacingCharacters(in: range, with: String(utf16CodeUnits: units, count: units.count))
        if let names {
            for name in names { anchors[name] = nil }
        } else {
            anchors = anchors.filter { !NSLocationInRange($0.value, range) }
        }
        if let indices {
            headings.removeSubrange(indices)
        } else {
            headings.removeAll { NSLocationInRange($0.offset, range) }
        }
    }

    /// Blanks everything outside `kept`, a range of UTF-16 offsets.
    nonisolated mutating func blank(outside kept: Range<Int>) {
        let length = (text as NSString).length
        let upper = min(kept.upperBound, length)
        let lower = min(kept.lowerBound, upper)
        blank(NSRange(location: upper, length: length - upper))
        blank(NSRange(location: 0, length: lower))
    }

    /// Maps markers as the actual cleaned text is tokenized. Splitting only
    /// at whitespace preserves inline words, CJK segmentation, punctuation,
    /// and the tokenizer's cross-chunk hyphen carry.
    nonisolated func appendWords(
        cleanedText: String, into words: inout [String], carry: inout String?
    ) -> [Int: Int] {
        var blockEnds = BlockEnds()
        return appendWords(cleanedText: cleanedText, into: &words, carry: &carry, blockEnds: &blockEnds)
    }

    /// ``appendWords(cleanedText:into:carry:)``, also marking in `blockEnds`
    /// the last word before each block break that has words after it. A
    /// hyphenated fragment waiting across a break marks its block's end only
    /// if it doesn't merge with the next word.
    nonisolated func appendWords(
        cleanedText: String, into words: inout [String], carry: inout String?, blockEnds: inout BlockEnds
    ) -> [Int: Int] {
        let offsets = Set([0] + Array(anchors.values) + headings.map(\.offset)).sorted()
        var marker = 0
        var blockBreak = 0
        var positions: [Int: Int] = [:]
        positions.reserveCapacity(offsets.count)

        let utf8 = cleanedText.utf8
        let scalars = cleanedText.unicodeScalars
        let end = utf8.endIndex
        var i = utf8.startIndex
        var utf16Offset = 0

        while i < end {
            // Skip whitespace, advancing utf16Offset.
            let b = utf8[i]
            if b < 0x80 {
                if b == 0x20 || (b >= 0x09 && b <= 0x0D) {
                    utf16Offset += 1
                    utf8.formIndex(after: &i)
                    continue
                }
            } else {
                let scalar = scalars[i]
                if scalar.properties.isWhitespace {
                    utf16Offset += scalar.utf16.count
                    i = scalars.index(after: i)
                    continue
                }
            }

            // Found start of a non-whitespace token (\S+).
            let tokenStart = i
            let tokenStartUTF16 = utf16Offset
            var hasASCIIWordChar = false
            var hasNonASCII = false

            while i < end {
                let c = utf8[i]
                if c < 0x80 {
                    if c == 0x20 || (c >= 0x09 && c <= 0x0D) { break }
                    if !hasASCIIWordChar
                        && ((c >= 0x61 && c <= 0x7A) || (c >= 0x41 && c <= 0x5A) || (c >= 0x30 && c <= 0x39)) {
                        hasASCIIWordChar = true
                    }
                    utf16Offset += 1
                    utf8.formIndex(after: &i)
                } else {
                    let scalar = scalars[i]
                    if scalar.properties.isWhitespace { break }
                    hasNonASCII = true
                    utf16Offset += scalar.utf16.count
                    i = scalars.index(after: i)
                }
            }

            let tokenEndUTF16 = utf16Offset
            let tokenSlice = cleanedText[tokenStart..<i]

            let before = words.count
            let pending = carry
            var startsBlock = false
            while blockBreak < blockBreaks.count, blockBreaks[blockBreak] < tokenStartUTF16 {
                startsBlock = true
                blockBreak += 1
            }
            if startsBlock, pending == nil, !words.isEmpty {
                blockEnds.mark(words.count - 1, as: .block)
            }
            Tokenizer.appendTokenizedText(tokenSlice, into: &words, carry: &carry, startsBlock: startsBlock)
            // A fragment that waited across the break without merging came
            // out as a word of its own, the last of the block before.
            if startsBlock, let pending, words.count > before, words[before] == pending {
                blockEnds.mark(before, as: .block)
            }

            let isReadable: Bool
            if hasASCIIWordChar {
                isReadable = true
            } else if hasNonASCII {
                isReadable = tokenSlice.unicodeScalars.contains(where: {
                    $0.properties.isAlphabetic || $0.properties.numericType != nil
                })
            } else {
                isReadable = false
            }
            guard isReadable else { continue }

            // A token that neither added a word nor became the carry was
            // joined onto the previous word as the second half of a number
            // unit (`2000` + `BCE`); its markers belong to that word.
            let joinedPrevious = carry == nil && words.count == before
            // An unmerged carry belongs to the previous chunk, not this one.
            let start = joinedPrevious
                ? before - 1
                : before + (pending != nil && words.count > before && words[before] == pending ? 1 : 0)
            while marker < offsets.count, offsets[marker] < tokenEndUTF16 {
                positions[offsets[marker]] = start
                marker += 1
            }
        }
        // Markers after the last readable token (or in an empty spine file)
        // have no destination; do not attach them to the next file's words.
        return positions
    }
}
