import Foundation

/// Who wrote a document, as Strobe keeps and shows it: one line naming its
/// authors, such as "Jane Austen", "Neil Gaiman and Terry Pratchett", or
/// "Ada Lovelace, Charles Babbage, and Mary Somerville".
///
/// Every source goes through here: an EPUB's creators, a PDF's author
/// attribute, Markdown front matter, a web page's byline, and what the person
/// types. Metadata is often junk (empty, "Unknown", the authoring software, a
/// username, an email address, "By Staff", a date glued on), and a wrong
/// author is worse than none, so a name that looks like junk is dropped.
/// What the person types is kept as typed.
nonisolated enum AuthorNames {
    /// Names shown before the rest are summed up as "others".
    static let maxShownNames = 3
    /// A longer "name" is a description or a list gone wrong.
    static let maxNameLength = 100
    /// The longest author line a person can type.
    static let maxEditedLength = 200

    // MARK: - The author line

    /// The author line for `names`, in their order: each field split into
    /// names (``split(_:)``), cleaned (``cleaned(_:)``), put in reading order
    /// (``readingOrder(_:fileAs:)``), and repeats dropped. Nil when no name
    /// is left.
    static func byline(_ names: [String]) -> String? {
        var seen: Set<String> = []
        var kept: [String] = []
        for field in names {
            for part in split(field) {
                guard let name = cleaned(part).map({ readingOrder($0) }) else { continue }
                if seen.insert(comparisonKey(name)).inserted {
                    kept.append(name)
                }
            }
        }
        return joined(kept)
    }

    /// `names` as one line: "A", "A and B", "A, B, and C", and past
    /// ``maxShownNames``, "A, B, C, and others". Names all in Arabic script
    /// join with "و" instead. Nil for no names.
    static func joined(_ names: [String]) -> String? {
        guard !names.isEmpty else { return nil }
        let isArabic = names.allSatisfy(isArabicScript)
        var shown = Array(names.prefix(maxShownNames))
        if names.count > maxShownNames {
            shown.append(isArabic ? "آخرون" : "others")
        }
        if isArabic {
            return shown.joined(separator: " و")
        }
        switch shown.count {
        case 1: return shown[0]
        case 2: return "\(shown[0]) and \(shown[1])"
        default: return shown.dropLast().joined(separator: ", ") + ", and " + shown[shown.count - 1]
        }
    }

    /// A field's names: split at semicolons and line ends, which never fall
    /// inside a name. Commas and "and" can ("Austen, Jane"; "Smith and
    /// Jones" as one byline), so those stay.
    static func split(_ field: String) -> [String] {
        field
            .split(whereSeparator: { $0 == ";" || $0 == "；" || $0 == "؛" || $0.isNewline })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// The author line a person typed: its whitespace collapsed, at most
    /// ``maxEditedLength`` characters, nil when blank. Kept as typed
    /// otherwise: they know who wrote it.
    static func edited(_ text: String) -> String? {
        let collapsed = collapsingWhitespace(text)
        guard !collapsed.isEmpty else { return nil }
        return String(collapsed.prefix(maxEditedLength))
    }

    // MARK: - One name

    /// One name with its whitespace collapsed and its surrounding quotes,
    /// stray punctuation, and "By" taken off; nil when what's left doesn't
    /// look like a person's name (``isPlausible(_:)``).
    static func cleaned(_ raw: String) -> String? {
        var name = collapsingWhitespace(raw).trimmingCharacters(in: edgePunctuation)
        if let prefix = firstMatch(of: leadingLabel, in: name) {
            name = String(name[prefix.upperBound...]).trimmingCharacters(in: edgePunctuation)
        }
        return isPlausible(name) ? name : nil
    }

    /// A name in reading order. A sort form, "Austen, Jane", turns to "Jane
    /// Austen" when the book marks it as one (`fileAs`, an EPUB's `file-as`,
    /// is the same text) or when it can't be anything else: one word, a
    /// comma, and up to three more. Two names with a comma between ("Jane
    /// Austen, Seth Grahame-Smith") and a suffix ("King, Jr.") stay.
    static func readingOrder(_ name: String, fileAs: String? = nil) -> String {
        let parts = name.split(separator: ",", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return name }
        let family = parts[0].trimmingCharacters(in: .whitespaces)
        let given = parts[1].trimmingCharacters(in: .whitespaces)
        guard !family.isEmpty, !given.isEmpty, !isSuffix(given) else { return name }
        let isMarked = fileAs.map { comparisonKey($0) == comparisonKey(name) } ?? false
        let familyWords = family.split(whereSeparator: \.isWhitespace).count
        let givenWords = given.split(whereSeparator: \.isWhitespace).count
        guard isMarked || (familyWords == 1 && givenWords <= 3) else { return name }
        return "\(given) \(family)"
    }

    /// Whether `name` reads as a person's (or a named group's) name: some
    /// letters, no digits, not too long, and none of what metadata fills the
    /// field with instead.
    static func isPlausible(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= maxNameLength,
              name.contains(where: \.isLetter),
              // Dates, times, usernames like "user123", and version numbers.
              !name.contains(where: \.isNumber),
              // Email addresses, links, paths, and markup.
              !name.contains(where: { "@/\\<>{}[]=_|".contains($0) }),
              firstMatch(of: domain, in: name) == nil else { return false }
        let key = comparisonKey(name)
        guard !junkNames.contains(key) else { return false }
        let words = Set(key.split(whereSeparator: { !$0.isLetter }).map(String.init))
        guard words.isDisjoint(with: junkWords) else { return false }
        // A username: one word of plain ASCII without a capital ("jsmith",
        // "admin"). A one-word name in any other script has no case.
        if !name.contains(where: \.isWhitespace),
           name.allSatisfy({ $0.isASCII }),
           !name.contains(where: \.isUppercase) {
            return false
        }
        return true
    }

    // MARK: - Sources

    /// A PDF's author attribute, unless it names the software that made the
    /// file (`software`: the creator and producer attributes) or is junk
    /// like any other.
    static func pdfAuthor(_ author: String?, software: [String?] = []) -> String? {
        guard let author else { return nil }
        let tools = Set(software.compactMap { $0 }.map(comparisonKey).filter { !$0.isEmpty })
        return byline(split(author).filter { !tools.contains(comparisonKey($0)) })
    }

    /// A web page's byline, as `ArticleExtractor.js` found it (names
    /// separated by semicolons). Each name is cut at what bylines run on
    /// into, "| March 3, 2024", "Updated 3:45 PM", or ", Staff Writer",
    /// before it's cleaned. Nil when nothing is left.
    static func webByline(_ raw: String?) -> String? {
        guard let raw else { return nil }
        return byline(split(raw).map(bylineName))
    }

    /// One name from a byline, without what follows it.
    static func bylineName(_ raw: String) -> String {
        var name = collapsingWhitespace(raw)
        // A date or "Updated" glued to the name: "Jane DoeMarch 3, 2024".
        name = gluedSuffix.stringByReplacingMatches(
            in: name, range: NSRange(name.startIndex..., in: name), withTemplate: " | "
        )
        for separator in ["|", "•", "·", " — ", " – ", " - "] {
            if let range = name.range(of: separator) {
                name = String(name[..<range.lowerBound])
            }
        }
        if let tail = firstMatch(of: trailingDate, in: name) {
            name = String(name[..<tail.lowerBound])
        }
        // "Jane Doe, Staff Writer": the name without the job.
        let parts = name.split(separator: ",")
        if parts.count == 2 {
            let job = Set(parts[1].lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init))
            if !job.isDisjoint(with: jobWords) {
                name = String(parts[0])
            }
        }
        return name.trimmingCharacters(in: edgePunctuation)
    }

    // MARK: - Helpers

    /// For telling names apart regardless of case, accents, and stray
    /// punctuation.
    static func comparisonKey(_ name: String) -> String {
        collapsingWhitespace(
            name.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
        ).trimmingCharacters(in: edgePunctuation.union(CharacterSet(charactersIn: ".")))
    }

    static func collapsingWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Whether every letter in `name` is in Arabic script.
    static func isArabicScript(_ name: String) -> Bool {
        var sawArabic = false
        for scalar in name.unicodeScalars where scalar.properties.isAlphabetic {
            switch scalar.value {
            case 0x0600...0x06FF, 0x0750...0x077F, 0x0870...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF:
                sawArabic = true
            default:
                return false
            }
        }
        return sawArabic
    }

    private static func isSuffix(_ part: String) -> Bool {
        let key = part.lowercased().replacingOccurrences(of: ".", with: "")
        return ["jr", "sr", "ii", "iii", "iv", "v", "phd", "md", "esq", "dds", "mba", "rn", "qc", "kc"].contains(key)
    }

    private static func firstMatch(of pattern: NSRegularExpression, in text: String) -> Range<String.Index>? {
        pattern.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
            .flatMap { Range($0.range, in: text) }
    }

    /// Taken off either end of a name.
    private static let edgePunctuation = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "\"'“”‘’„«»‹›,;:|•·*-–—،؛"))

    /// "By", "Written by", "Author:", and their Arabic counterparts.
    private static let leadingLabel = try! NSRegularExpression(
        pattern: #"^(?:(?:(?:written|words|story|text|posted|reported|article)\s+)?by\b\s*:?\s*|authors?\s*:\s*|(?:بقلم|تأليف|كتبه|كتابة)\s*:?\s*)"#,
        options: [.caseInsensitive]
    )

    /// A web domain, which a site's name in the author field often is.
    private static let domain = try! NSRegularExpression(
        pattern: #"(?:^|\s)(?:www\.|[\p{L}-]{2,}\.(?:com|org|net|edu|gov|io|co|info|biz|blog|news|me|tv|uk|us|ca|au|de|fr|es|it|nl|ru|jp|cn|in|ar|sa|eg|ae|qa|ma)(?:$|\s))"#,
        options: [.caseInsensitive]
    )

    /// Where a byline glues on a date or "Updated" without a space: after a
    /// lowercase letter, a capitalized month followed by a day, or one of
    /// the words news sites put there.
    private static let gluedSuffix = try! NSRegularExpression(
        pattern: #"(?<=\p{Ll})(?=(?:Updated|Published|Posted|Modified)\b|(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\.?\s*\d)"#
    )

    /// What follows a name in a byline: "Updated …", "Published …", or a
    /// date ("on Monday, March 3", "3 March", "2024-03-03").
    private static let trailingDate = try! NSRegularExpression(
        pattern: #"(?:^|[\s,]+)(?:(?:last\s+)?(?:updated|published|posted|modified)\b|(?:on\s+)?(?:(?:mon|tue|tues|wed|thu|thur|thurs|fri|sat|sun)(?:day|nesday|sday|urday)?\.?,?\s+)?(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*\.?\s+\d|(?:on\s+)?\d)"#,
        options: [.caseInsensitive]
    )

    /// Whole values that name no one, compared by ``comparisonKey(_:)``.
    private static let junkNames: Set<String> = [
        "author", "authors", "unknown", "unknown author", "n a", "na", "none", "null", "nil",
        "undefined", "default", "untitled", "test", "editor", "editors", "the editors", "various",
        "various authors", "name", "author name", "your name", "first last", "firstname lastname",
        "me", "mr", "mrs", "ms", "dr", "x", "hp", "dell", "lenovo", "asus", "acer", "apple",
        "غير معروف", "مجهول", "المؤلف", "الكاتب",
    ]

    /// Words that mark a value as a site, a role, or software rather than a
    /// person: "By Staff", "Editorial Team", "Windows User", "Microsoft
    /// Word", "Adobe Acrobat".
    private static let junkWords: Set<String> = [
        "staff", "editorial", "newsroom", "admin", "administrator", "webmaster", "user", "users",
        "owner", "guest", "contributor", "contributors", "desk", "team", "unknown",
        "microsoft", "adobe", "acrobat", "latex", "pdftex", "pdflatex", "xetex", "ghostscript",
        "libreoffice", "openoffice", "indesign", "distiller", "quartz", "calibre", "scansnap",
        "scanner", "pdf", "winword", "msword", "wkhtmltopdf",
    ]

    /// Jobs a byline names after a comma.
    private static let jobWords: Set<String> = [
        "writer", "reporter", "correspondent", "editor", "contributor", "columnist", "staff",
        "journalist", "producer", "photographer", "analyst", "intern",
    ]
}
