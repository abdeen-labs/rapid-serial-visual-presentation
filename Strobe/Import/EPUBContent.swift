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

    nonisolated private static let tagPattern = try! NSRegularExpression(
        pattern: #"<!--[\s\S]*?-->|<(?:"[^"]*"|'[^']*'|[^'">])*>"#
    )
    nonisolated private static let attributePattern = try! NSRegularExpression(
        pattern: #"([\w:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')"#
    )
    nonisolated private static let tokenPattern = try! NSRegularExpression(pattern: #"\S+"#)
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
        let html = TextDecoding.decodeMarkup(data) as NSString
        var result = EPUBContent()
        var length = 0
        var cursor = 0
        var skipped: [String] = []
        var heading: (tag: String, offset: Int)?
        var boilerplate: (tag: String, depth: Int, start: Int, anchors: [String], firstHeading: Int)?
        var boilerplateRegions: [(range: NSRange, anchors: [String], headings: Range<Int>)] = []
        var inCell = false

        func append(_ text: String) {
            result.text.append(text)
            length += text.utf16.count
        }
        func appendText(until end: Int) {
            if skipped.isEmpty, end > cursor {
                append(EPUBTextExtractor.resolveHTMLEntities(
                    html.substring(with: NSRange(location: cursor, length: end - cursor))
                ))
            }
        }

        tagPattern.enumerateMatches(in: html as String, range: NSRange(location: 0, length: html.length)) { match, _, _ in
            guard let match else { return }
            appendText(until: match.range.location)
            cursor = NSMaxRange(match.range)
            let raw = html.substring(with: match.range)
            guard !raw.hasPrefix("<!"), !raw.hasPrefix("<?") else { return }
            let body = String(raw.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
            let closing = body.hasPrefix("/")
            let name = body.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                .split(whereSeparator: { $0.isWhitespace || $0 == "/" }).first.map(String.init)?.lowercased() ?? ""

            if removingGutenbergBoilerplate {
                let selfClosing = body.hasSuffix("/")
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
                else if !closing, options.skippedTags.contains(name), !body.hasSuffix("/") { skipped.append(name) }
                return
            }
            if !closing, options.skippedTags.contains(name) {
                if !body.hasSuffix("/") { skipped.append(name) }
                return
            }
            if closing, let active = heading, active.tag == name {
                let title = (result.text as NSString).substring(from: active.offset)
                    .split(whereSeparator: \.isWhitespace).joined(separator: " ")
                if !title.isEmpty {
                    result.headings.append((title, active.offset, Int(active.tag.dropFirst()) ?? 1))
                }
                heading = nil
            }
            if options.readsTables, ["td", "th", "tr", "table"].contains(name) {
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
            guard !closing else { return }

            let attributes = body as NSString
            attributePattern.enumerateMatches(in: body, range: NSRange(location: 0, length: attributes.length)) { attribute, _, _ in
                guard let attribute else { return }
                let key = attributes.substring(with: attribute.range(at: 1)).lowercased()
                guard key == "id" || key == "xml:id" || (name == "a" && key == "name") else { return }
                let range = attribute.range(at: attribute.range(at: 2).location == NSNotFound ? 3 : 2)
                let value = EPUBTextExtractor.resolveHTMLEntities(attributes.substring(with: range))
                if !value.isEmpty, result.anchors[value] == nil {
                    result.anchors[value] = length
                    boilerplate?.anchors.append(value)
                }
            }
            if ["h1", "h2", "h3", "h4", "h5", "h6"].contains(name) {
                heading = (name, length)
            }
        }
        appendText(until: html.length)
        for region in boilerplateRegions.reversed()
        where GutenbergBoilerplate.mentionsGutenberg((result.text as NSString).substring(with: region.range)) {
            result.blank(region.range, anchors: region.anchors, headings: region.headings)
        }
        return result
    }

    /// Whether a start tag's id or class marks Project Gutenberg's header
    /// or footer.
    nonisolated private static func isGutenbergBoilerplate(_ body: String) -> Bool {
        guard body.range(of: "pg", options: .caseInsensitive) != nil else { return false }
        let attributes = body as NSString
        var found = false
        attributePattern.enumerateMatches(in: body, range: NSRange(location: 0, length: attributes.length)) { attribute, _, stop in
            guard let attribute else { return }
            let key = attributes.substring(with: attribute.range(at: 1)).lowercased()
            let value = attributes.substring(with: attribute.range(at: attribute.range(at: 2).location == NSNotFound ? 3 : 2))
            if (key == "id" && GutenbergBoilerplate.isBoilerplate(id: value))
                || (key == "class" && GutenbergBoilerplate.isBoilerplate(classList: value)) {
                found = true
                stop.pointee = true
            }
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
        let text = cleanedText as NSString
        Self.tokenPattern.enumerateMatches(in: cleanedText, range: NSRange(location: 0, length: text.length)) { match, _, _ in
            guard let match else { return }
            let before = words.count
            let pending = carry
            let token = text.substring(with: match.range)
            var startsBlock = false
            while blockBreak < blockBreaks.count, blockBreaks[blockBreak] < match.range.location {
                startsBlock = true
                blockBreak += 1
            }
            if startsBlock, pending == nil, !words.isEmpty {
                blockEnds.mark(words.count - 1, as: .block)
            }
            Tokenizer.appendTokenizedText(token, into: &words, carry: &carry, startsBlock: startsBlock)
            // A fragment that waited across the break without merging came
            // out as a word of its own, the last of the block before.
            if startsBlock, let pending, words.count > before, words[before] == pending {
                blockEnds.mark(before, as: .block)
            }
            guard token.unicodeScalars.contains(where: {
                $0.properties.isAlphabetic || $0.properties.numericType != nil
            }) else { return }
            // A token that neither added a word nor became the carry was
            // joined onto the previous word as the second half of a number
            // unit (`2000` + `BCE`); its markers belong to that word.
            let joinedPrevious = carry == nil && words.count == before
            // An unmerged carry belongs to the previous chunk, not this one.
            let start = joinedPrevious
                ? before - 1
                : before + (pending != nil && words.count > before && words[before] == pending ? 1 : 0)
            while marker < offsets.count, offsets[marker] < NSMaxRange(match.range) {
                positions[offsets[marker]] = start
                marker += 1
            }
        }
        // Markers after the last readable token (or in an empty spine file)
        // have no destination; do not attach them to the next file's words.
        return positions
    }
}
