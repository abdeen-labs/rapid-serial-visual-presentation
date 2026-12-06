import Foundation

/// Finds Project Gutenberg's header, license, and donation text around a
/// book, so the book reads as the book.
///
/// Project Gutenberg marks it two ways:
/// - **Elements:** its current EPUBs and HTML wrap the header and footer in
///   elements with `id="pg-header"` and `id="pg-footer"` and the class
///   `pg-boilerplate` (``isBoilerplate(id:)``, ``isBoilerplate(classList:)``).
///   ``EPUBContent`` drops such an element when its text mentions Project
///   Gutenberg.
/// - **Marker lines:** its plain-text files and older EPUBs put the book
///   between `*** START OF THE PROJECT GUTENBERG EBOOK … ***` and
///   `*** END OF THE PROJECT GUTENBERG EBOOK … ***` (with `THIS` and
///   `ETEXT` variants, older `*END*THE SMALL PRINT!` headers, and an
///   `End of the Project Gutenberg EBook of …` line before the END marker).
///   ``bookBounds(in:)`` finds them.
///
/// When in doubt, it keeps the text: a START marker needs an END marker
/// after it, the text before START must be short and mention Project
/// Gutenberg, the text after END must mention it or be empty, and a book
/// must remain between them.
nonisolated enum GutenbergBoilerplate {

    /// The ids Project Gutenberg gives its header and footer elements.
    static let boilerplateIDs: Set<String> = ["pg-header", "pg-footer", "pg-smallprint"]
    /// The classes it gives them (the underscore form is ebookmaker's own
    /// intermediate one, which some files kept).
    static let boilerplateClasses: Set<String> = ["pg-boilerplate", "pg_boilerplate"]

    static func isBoilerplate(id: String) -> Bool {
        boilerplateIDs.contains(id.lowercased())
    }

    static func isBoilerplate(classList: String) -> Bool {
        classList.split(whereSeparator: \.isWhitespace).contains { boilerplateClasses.contains($0.lowercased()) }
    }

    /// Whether `text` names Project Gutenberg, as its header and license do.
    static func mentionsGutenberg(_ text: String) -> Bool {
        text.range(of: "gutenberg", options: .caseInsensitive) != nil
    }

    // MARK: - Marker lines

    /// A place in one of several texts, as a UTF-16 offset.
    nonisolated struct Position: Equatable {
        var section: Int
        var offset: Int
    }

    /// Where the book starts and where it ends (exclusive).
    nonisolated struct Bounds: Equatable {
        var start: Position
        var end: Position
    }

    /// The text before the START marker is PG's header, a few hundred
    /// words; the oldest "small print" headers run near two thousand. More
    /// than this before a START marker means the marker isn't PG's header.
    static let maxHeaderWords = 5_000

    private static let startPattern = try! NSRegularExpression(
        pattern: #"\*+[ \t]*START[ \t]+OF[ \t]+TH(?:E|IS)[ \t]+PROJECT[ \t]+GUTENBERG"#,
        options: .caseInsensitive
    )
    private static let smallPrintPattern = try! NSRegularExpression(
        pattern: #"\*+[ \t]*END\*?[ \t]*THE[ \t]+SMALL[ \t]+PRINT"#,
        options: .caseInsensitive
    )
    private static let endPattern = try! NSRegularExpression(
        pattern: #"\*+[ \t]*END[ \t]+OF[ \t]+(?:TH(?:E|IS)[ \t]+)?PROJECT[ \t]+GUTENBERG"#,
        options: .caseInsensitive
    )
    /// `End of the Project Gutenberg EBook of …`, `End of Project
    /// Gutenberg's …`: a line of its own just before the END marker.
    private static let endLinePattern = try! NSRegularExpression(
        pattern: #"^[ \t]*End[ \t]+of[ \t]+(?:the[ \t]+)?Project[ \t]+Gutenberg"#,
        options: [.caseInsensitive, .anchorsMatchLines]
    )
    private static let closingStars = try! NSRegularExpression(pattern: #"\*{3}"#)
    /// The volunteers' credit that follows the START marker in plain text.
    private static let creditPattern = try! NSRegularExpression(
        pattern: #"[ \t]*(?:Produced[ \t]+by|E-?text[ \t]+prepared[ \t]+by)\b"#,
        options: .caseInsensitive
    )
    private static let blankLine = try! NSRegularExpression(pattern: #"\n[ \t]*\n"#)

    /// The book in a Project Gutenberg plain-text file, without the header
    /// before it and the license after it; nil unless both markers are
    /// found as ``bookBounds(in:)`` requires.
    static func book(in text: String) -> String? {
        guard let bounds = bookBounds(in: [text]) else { return nil }
        return (text as NSString).substring(with: NSRange(
            location: bounds.start.offset, length: bounds.end.offset - bounds.start.offset
        ))
    }

    /// Where the book starts and ends in `sections` (an EPUB's spine
    /// documents in order, or one plain text): after the START marker line
    /// (and a volunteers' credit paragraph right after it), and before the
    /// END marker, or the `End of the Project Gutenberg EBook` line before
    /// it. Nil when the markers aren't both there or anything about them
    /// is in doubt: more than ``maxHeaderWords`` before START, a header
    /// that doesn't mention Project Gutenberg, text after the END line that
    /// doesn't either, or no book between them.
    static func bookBounds(in sections: [String]) -> Bounds? {
        let texts = sections.map { $0 as NSString }
        let origin = Position(section: 0, offset: 0)
        let isSmallPrint: Bool
        let marker: (position: Position, range: NSRange)
        if let start = firstMatch(of: startPattern, in: texts, from: origin) {
            marker = start
            isSmallPrint = false
        } else if let smallPrint = firstMatch(of: smallPrintPattern, in: texts, from: origin) {
            marker = smallPrint
            isSmallPrint = true
        } else {
            return nil
        }

        let markerText = texts[marker.position.section]
        var start = Position(
            section: marker.position.section,
            offset: bookStart(after: marker.range, in: markerText, closedByStars: !isSmallPrint)
        )
        start.offset = skippingCredit(from: start.offset, in: markerText)

        let ends = [endPattern, endLinePattern].compactMap { firstMatch(of: $0, in: texts, from: start) }
        guard let end = ends.min(by: { ($0.position.section, $0.position.offset) < ($1.position.section, $1.position.offset) })
        else { return nil }

        // The header: short, and Project Gutenberg's.
        let header = (0...marker.position.section).map { i in
            i == marker.position.section
                ? texts[i].substring(to: marker.range.location)
                : texts[i] as String
        }
        var headerWords = 0
        for part in header {
            headerWords += part.split(whereSeparator: \.isWhitespace).count
            guard headerWords <= maxHeaderWords else { return nil }
        }
        guard !header.contains(where: hasLetters) || header.contains(where: mentionsGutenberg) else { return nil }

        // The footer: Project Gutenberg's license, or nothing past the END
        // line.
        let endText = texts[end.position.section]
        let endLineEnd = NSMaxRange(endText.lineRange(for: end.range))
        let laterSections = (end.position.section + 1..<texts.count).map { texts[$0] as String }
        let afterLine = [endText.substring(from: endLineEnd)] + laterSections
        let afterMarker = [endText.substring(from: NSMaxRange(end.range))] + laterSections
        guard !afterLine.contains(where: hasLetters) || afterMarker.contains(where: mentionsGutenberg) else { return nil }

        // A book between them.
        let book = (start.section...end.position.section).contains { i in
            let lower = i == start.section ? start.offset : 0
            let upper = i == end.position.section ? end.position.offset : texts[i].length
            guard upper > lower else { return false }
            return hasLetters(texts[i].substring(with: NSRange(location: lower, length: upper - lower)))
        }
        guard book else { return nil }

        return Bounds(start: start, end: end.position)
    }

    private static func hasLetters(_ text: String) -> Bool {
        text.rangeOfCharacter(from: .letters) != nil
    }

    /// The first match at or after `position`, searching section by section.
    private static func firstMatch(
        of pattern: NSRegularExpression, in texts: [NSString], from position: Position
    ) -> (position: Position, range: NSRange)? {
        for section in position.section..<texts.count {
            let text = texts[section]
            let lower = section == position.section ? min(position.offset, text.length) : 0
            let range = NSRange(location: lower, length: text.length - lower)
            if let match = pattern.firstMatch(in: text as String, range: range) {
                return (Position(section: section, offset: match.range.location), match.range)
            }
        }
        return nil
    }

    /// Where the book starts after a marker: after the `***` closing a
    /// START marker, which may wrap onto the next lines with the title, or
    /// else at the end of the marker's line.
    private static func bookStart(after marker: NSRange, in text: NSString, closedByStars: Bool) -> Int {
        let after = NSMaxRange(marker)
        if closedByStars {
            let window = NSRange(location: after, length: min(500, text.length - after))
            if let stars = closingStars.firstMatch(in: text as String, range: window) {
                let between = text.substring(with: NSRange(location: after, length: stars.range.location - after))
                if between.filter({ $0 == "\n" }).count <= 2 { return NSMaxRange(stars.range) }
            }
        }
        return NSMaxRange(text.lineRange(for: NSRange(location: marker.location, length: 0)))
    }

    /// Past a "Produced by …" paragraph that opens the book, when a blank
    /// line ends it within a few hundred characters.
    private static func skippingCredit(from offset: Int, in text: NSString) -> Int {
        var first = offset
        while first < text.length, CharacterSet.whitespacesAndNewlines.contains(
            Unicode.Scalar(text.character(at: first)) ?? " "
        ) {
            first += 1
        }
        guard first < text.length else { return offset }
        let lineStart = text.lineRange(for: NSRange(location: first, length: 0)).location
        guard creditPattern.firstMatch(
            in: text as String, options: .anchored, range: NSRange(location: lineStart, length: text.length - lineStart)
        ) != nil else { return offset }
        let window = NSRange(location: first, length: min(600, text.length - first))
        guard let end = blankLine.firstMatch(in: text as String, range: window) else { return offset }
        return NSMaxRange(end.range)
    }
}
