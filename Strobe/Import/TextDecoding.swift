import Foundation

/// Turns the bytes of a text file into its text, whatever encoding it was
/// saved in.
///
/// Call ``decode(_:)`` for plain bytes and ``decodeMarkup(_:)`` for an HTML
/// or XML document, which may declare its encoding. Both decide in order:
///
/// 1. A byte order mark (UTF-8, UTF-16, or UTF-32) decides.
/// 2. UTF-16 without one is recognized when most of its text is Latin: one
///    byte of nearly every pair is zero.
/// 3. Valid UTF-8 is read as is, the fast path.
/// 4. Text that is mostly UTF-8 with a few broken bytes stays UTF-8 with
///    replacement characters, as before.
/// 5. Markup only: a declared charset (`<?xml … encoding=…?>`,
///    `<meta charset=…>`, or `http-equiv`), when the bytes decode in it.
/// 6. A legacy encoding, only when the text reads as that encoding's
///    language: a CJK multibyte encoding (Shift-JIS, EUC-JP, GB18030, Big5,
///    or Korean) whose byte grammar holds for the whole file and whose text
///    is mostly that language's common characters; Arabic (Windows-1256 or
///    ISO-8859-6) that forms Arabic words; or Latin text (Windows-1252, or
///    Mac Roman when it reads better) with no stray symbols, case changes
///    inside words, or long runs of accented letters.
/// 7. Otherwise UTF-8 with replacement characters, as Strobe always read
///    text: a confident wrong guess would be worse.
///
/// Foundation's `NSString.stringEncoding(for:…)` isn't used: its guesses on
/// short text are opaque and change between OS releases, and it can't say
/// how sure it is, so it can't fall back to step 7.
///
/// Pure and `nonisolated`. The work is linear in the file's size; the
/// language checks look at a sample of at most ``sampleBytes``.
nonisolated enum TextDecoding {

    /// What was read, and the encoding it was read in. Lossy UTF-8 reports
    /// `.utf8`.
    nonisolated struct Decoded: Equatable {
        let text: String
        let encoding: String.Encoding
    }

    /// The text in plain bytes.
    static func decode(_ data: Data) -> String {
        decoded(data).text
    }

    /// The text in an HTML or XML document's bytes, honoring the charset it
    /// declares when the bytes decode in it. The markup stays in the text.
    static func decodeMarkup(_ data: Data) -> String {
        decoded(data, readingDeclaration: true).text
    }

    /// ``decode(_:)`` or ``decodeMarkup(_:)``, with the encoding chosen.
    static func decoded(_ data: Data, readingDeclaration: Bool = false) -> Decoded {
        guard !data.isEmpty else { return Decoded(text: "", encoding: .utf8) }
        return data.withUnsafeBytes { raw in
            decoded(raw.bindMemory(to: UInt8.self), data: data, readingDeclaration: readingDeclaration)
        }
    }

    // MARK: - Encodings

    /// Shift-JIS as Windows writes it (CP932, `kCFStringEncodingDOSJapanese`).
    static let shiftJIS = foundationEncoding(0x0420)
    /// GB18030, a superset of GBK and GB2312.
    static let gb18030 = foundationEncoding(0x0632)
    static let big5 = foundationEncoding(0x0A03)
    /// Korean as Windows writes it (CP949, `kCFStringEncodingDOSKorean`), a
    /// superset of EUC-KR.
    static let korean = foundationEncoding(0x0422)
    static let windowsArabic = foundationEncoding(0x0506)
    static let isoArabic = foundationEncoding(0x0206)

    private static func foundationEncoding(_ cfEncoding: UInt32) -> String.Encoding {
        String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cfEncoding))
    }

    // MARK: - Deciding

    /// The language checks read at most this much of a file.
    static let sampleBytes = 256 << 10

    private static func decoded(
        _ bytes: UnsafeBufferPointer<UInt8>, data: Data, readingDeclaration: Bool
    ) -> Decoded {
        if let mark = ByteOrderMark(bytes) { return mark.decode(bytes) }

        if let bigEndian = bomlessUTF16(bytes),
           let text = utf16(bytes, from: 0, bigEndian: bigEndian, strict: true) {
            return Decoded(text: text, encoding: bigEndian ? .utf16BigEndian : .utf16LittleEndian)
        }

        if let text = String(data: data, encoding: .utf8) {
            return Decoded(text: text, encoding: .utf8)
        }

        let lossy = Decoded(text: String(decoding: data, as: UTF8.self), encoding: .utf8)
        let stats = utf8Stats(bytes)
        if stats.sequences > 0, stats.invalid * 20 <= stats.sequences { return lossy }

        if readingDeclaration, let declared = declaredEncoding(bytes), declared != .utf8,
           let text = String(data: data, encoding: declared) {
            return Decoded(text: text, encoding: declared)
        }

        return legacy(bytes, data: data) ?? lossy
    }

    // MARK: - Unicode

    nonisolated private enum ByteOrderMark {
        case utf8, utf16LE, utf16BE, utf32LE, utf32BE

        init?(_ b: UnsafeBufferPointer<UInt8>) {
            if b.count >= 4, b.count % 4 == 0, b[0] == 0xFF, b[1] == 0xFE, b[2] == 0, b[3] == 0 {
                self = .utf32LE
            } else if b.count >= 4, b[0] == 0, b[1] == 0, b[2] == 0xFE, b[3] == 0xFF {
                self = .utf32BE
            } else if b.count >= 3, b[0] == 0xEF, b[1] == 0xBB, b[2] == 0xBF {
                self = .utf8
            } else if b.count >= 2, b[0] == 0xFF, b[1] == 0xFE {
                self = .utf16LE
            } else if b.count >= 2, b[0] == 0xFE, b[1] == 0xFF {
                self = .utf16BE
            } else {
                return nil
            }
        }

        /// The text after the mark; broken sequences become U+FFFD.
        func decode(_ b: UnsafeBufferPointer<UInt8>) -> Decoded {
            switch self {
            case .utf8:
                Decoded(text: String(decoding: UnsafeBufferPointer(rebasing: b[3...]), as: UTF8.self), encoding: .utf8)
            case .utf16LE:
                Decoded(text: TextDecoding.utf16(b, from: 2, bigEndian: false, strict: false) ?? "", encoding: .utf16LittleEndian)
            case .utf16BE:
                Decoded(text: TextDecoding.utf16(b, from: 2, bigEndian: true, strict: false) ?? "", encoding: .utf16BigEndian)
            case .utf32LE:
                Decoded(text: TextDecoding.utf32(b, from: 4, bigEndian: false), encoding: .utf32LittleEndian)
            case .utf32BE:
                Decoded(text: TextDecoding.utf32(b, from: 4, bigEndian: true), encoding: .utf32BigEndian)
            }
        }
    }

    /// Whether the bytes look like UTF-16 without a mark, and which byte
    /// order: at least 30% of the sampled pairs have a zero on one side and
    /// almost none on the other, as Latin text does. Nil otherwise.
    private static func bomlessUTF16(_ b: UnsafeBufferPointer<UInt8>) -> Bool? {
        let count = min(b.count, 64 << 10) & ~1
        guard count >= 4 else { return nil }
        var evenZeros = 0
        var oddZeros = 0
        for i in 0..<count where b[i] == 0 {
            if i & 1 == 0 { evenZeros += 1 } else { oddZeros += 1 }
        }
        let pairs = count / 2
        if oddZeros * 10 >= pairs * 3, evenZeros * 20 <= oddZeros { return false }
        if evenZeros * 10 >= pairs * 3, oddZeros * 20 <= evenZeros { return true }
        return nil
    }

    /// UTF-16 from `start`. Strict decoding (for text without a mark) fails
    /// on an odd length, an unpaired surrogate, or a NUL character.
    private static func utf16(
        _ b: UnsafeBufferPointer<UInt8>, from start: Int, bigEndian: Bool, strict: Bool
    ) -> String? {
        let byteCount = b.count - start
        if strict, byteCount % 2 != 0 { return nil }
        let count = byteCount / 2
        var units = [UInt16](repeating: 0, count: count)
        for k in 0..<count {
            let first = UInt16(b[start + 2 * k])
            let second = UInt16(b[start + 2 * k + 1])
            units[k] = bigEndian ? first << 8 | second : second << 8 | first
        }
        if strict {
            guard !units.contains(0) else { return nil }
            var iterator = units.makeIterator()
            var codec = UTF16()
            scanning: while true {
                switch codec.decode(&iterator) {
                case .scalarValue: continue
                case .emptyInput: break scanning
                case .error: return nil
                }
            }
        }
        return String(decoding: units, as: UTF16.self)
    }

    private static func utf32(_ b: UnsafeBufferPointer<UInt8>, from start: Int, bigEndian: Bool) -> String {
        let count = (b.count - start) / 4
        var units = [UInt32](repeating: 0, count: count)
        for k in 0..<count {
            let i = start + 4 * k
            let bytes = (UInt32(b[i]), UInt32(b[i + 1]), UInt32(b[i + 2]), UInt32(b[i + 3]))
            units[k] = bigEndian
                ? bytes.0 << 24 | bytes.1 << 16 | bytes.2 << 8 | bytes.3
                : bytes.3 << 24 | bytes.2 << 16 | bytes.1 << 8 | bytes.0
        }
        return String(decoding: units, as: UTF32.self)
    }

    /// How many well-formed multibyte UTF-8 sequences the bytes hold, and
    /// how many bytes start no well-formed character.
    private static func utf8Stats(_ b: UnsafeBufferPointer<UInt8>) -> (sequences: Int, invalid: Int) {
        var sequences = 0
        var invalid = 0
        var i = 0
        let n = b.count
        while i < n {
            let lead = b[i]
            if lead < 0x80 { i += 1; continue }
            let length: Int
            var low: UInt8 = 0x80
            var high: UInt8 = 0xBF
            switch lead {
            case 0xC2...0xDF: length = 2
            case 0xE0: length = 3; low = 0xA0
            case 0xE1...0xEC, 0xEE...0xEF: length = 3
            case 0xED: length = 3; high = 0x9F
            case 0xF0: length = 4; low = 0x90
            case 0xF1...0xF3: length = 4
            case 0xF4: length = 4; high = 0x8F
            default: length = 0
            }
            var wellFormed = length > 0 && i + length <= n
            if wellFormed {
                for k in 1..<length {
                    let byte = b[i + k]
                    let (lowest, highest): (UInt8, UInt8) = k == 1 ? (low, high) : (0x80, 0xBF)
                    if byte < lowest || byte > highest { wellFormed = false; break }
                }
            }
            if wellFormed {
                sequences += 1
                i += length
            } else {
                invalid += 1
                i += 1
            }
        }
        return (sequences, invalid)
    }

    // MARK: - Declared charsets

    /// The document's head is read as Latin-1 to find a declaration.
    private static let declarationWindow = 1024

    private static let xmlDeclarationPattern = try! NSRegularExpression(
        pattern: #"^\s*<\?xml\s[^>]*?encoding\s*=\s*["']\s*([A-Za-z0-9._:-]+)"#,
        options: .caseInsensitive
    )
    /// `<meta charset="…">` and `<meta http-equiv="Content-Type" content="…; charset=…">`.
    private static let metaCharsetPattern = try! NSRegularExpression(
        pattern: #"<meta\s[^>]*?charset\s*=\s*["']?\s*([A-Za-z0-9._:-]+)"#,
        options: .caseInsensitive
    )

    /// The encoding an XML declaration or HTML `<meta>` declares, if
    /// Foundation can decode it.
    private static func declaredEncoding(_ b: UnsafeBufferPointer<UInt8>) -> String.Encoding? {
        var head = ""
        head.unicodeScalars.append(contentsOf: b.prefix(declarationWindow).map { Unicode.Scalar($0) })
        let range = NSRange(location: 0, length: (head as NSString).length)
        for pattern in [xmlDeclarationPattern, metaCharsetPattern] {
            if let match = pattern.firstMatch(in: head, range: range),
               let labelRange = Range(match.range(at: 1), in: head) {
                return encoding(forLabel: String(head[labelRange]))
            }
        }
        return nil
    }

    /// The encoding an IANA charset label names. As browsers do, Latin-1
    /// and ASCII labels read as Windows-1252, whose extra characters (curly
    /// quotes, dashes) are what such files usually hold, and a UTF-16 or
    /// UTF-32 label is ignored: a declaration readable as ASCII can't be right.
    static func encoding(forLabel label: String) -> String.Encoding? {
        switch label.lowercased() {
        case "utf-8", "utf8", "unicode-1-1-utf-8":
            return .utf8
        case "iso-8859-1", "iso8859-1", "iso_8859-1", "latin1", "l1", "cp819", "ibm819",
             "us-ascii", "ascii", "windows-1252", "cp1252", "x-cp1252":
            return .windowsCP1252
        case "utf-16", "utf-16le", "utf-16be", "utf-32", "utf-32le", "utf-32be", "ucs-2":
            return nil
        case "shift_jis", "shift-jis", "sjis", "x-sjis", "ms_kanji", "csshiftjis", "windows-31j", "cp932":
            return shiftJIS
        case "gb2312", "gbk", "gb18030", "x-gbk", "cp936", "euc-cn", "csgb2312":
            return gb18030
        case "euc-kr", "cseuckr", "ks_c_5601-1987", "cp949", "windows-949", "x-windows-949":
            return korean
        case let other:
            let cfEncoding = CFStringConvertIANACharSetNameToEncoding(other as CFString)
            guard cfEncoding != kCFStringEncodingInvalidId else { return nil }
            return foundationEncoding(cfEncoding)
        }
    }

    // MARK: - Legacy encodings

    nonisolated private enum Grammar {
        case shiftJIS, eucJP, gb18030, big5, korean
    }

    nonisolated private enum Script {
        case japanese, chinese, korean
    }

    private static let cjkCandidates: [(grammar: Grammar, encoding: String.Encoding, script: Script)] = [
        (.shiftJIS, shiftJIS, .japanese),
        (.eucJP, .japaneseEUC, .japanese),
        (.gb18030, gb18030, .chinese),
        (.big5, big5, .chinese),
        (.korean, korean, .korean),
    ]

    /// A CJK decoding counts when at least this share of its characters
    /// (punctuation aside) are the language's common ones. A wrong CJK
    /// decoding scores near 0.1 at most, a right one 0.4 or more.
    private static let cjkMinimumScore = 0.2
    /// An Arabic decoding counts when this share of its characters are
    /// Arabic letters among other Arabic letters.
    private static let arabicMinimumScore = 0.6
    /// Latin text may have one odd character in this many.
    private static let latinOddityRatio = 8

    /// The text in a legacy encoding, when one reads convincingly; nil
    /// when unsure.
    private static func legacy(_ b: UnsafeBufferPointer<UInt8>, data: Data) -> Decoded? {
        guard let range = sampleRange(b) else { return nil }
        let sample = Data(buffer: UnsafeBufferPointer(rebasing: b[range]))

        var cjk: (score: Double, encoding: String.Encoding)?
        for candidate in cjkCandidates where matches(candidate.grammar, b) {
            guard let text = String(data: sample, encoding: candidate.encoding) else { continue }
            let score = cjkScore(text, script: candidate.script)
            if score >= cjkMinimumScore, score > (cjk?.score ?? 0) {
                cjk = (score, candidate.encoding)
            }
        }
        if let cjk {
            return String(data: data, encoding: cjk.encoding).map { Decoded(text: $0, encoding: cjk.encoding) }
        }

        var arabic: (score: Double, encoding: String.Encoding)?
        for encoding in [windowsArabic, isoArabic] {
            guard let text = String(data: sample, encoding: encoding) else { continue }
            let score = arabicScore(text)
            if score >= arabicMinimumScore, score > (arabic?.score ?? 0) {
                arabic = (score, encoding)
            }
        }
        if let arabic {
            return String(data: data, encoding: arabic.encoding).map { Decoded(text: $0, encoding: arabic.encoding) }
        }

        // Windows-1252 leaves five bytes undefined; Latin-1 reads them as
        // controls, which count as odd.
        let windows = String(data: sample, encoding: .windowsCP1252).map { ($0, String.Encoding.windowsCP1252) }
            ?? String(data: sample, encoding: .isoLatin1).map { ($0, String.Encoding.isoLatin1) }
        guard let windows else { return nil }
        var latin = (encoding: windows.1, oddities: latinOddities(windows.0))
        if let mac = String(data: sample, encoding: .macOSRoman) {
            let oddities = latinOddities(mac)
            if oddities.odd < latin.oddities.odd { latin = (String.Encoding.macOSRoman, oddities) }
        }
        guard latin.oddities.nonASCII > 0,
              latin.oddities.odd * latinOddityRatio <= latin.oddities.nonASCII else { return nil }
        if let text = String(data: data, encoding: latin.encoding) {
            return Decoded(text: text, encoding: latin.encoding)
        }
        if latin.encoding == .windowsCP1252, let text = String(data: data, encoding: .isoLatin1) {
            return Decoded(text: text, encoding: .isoLatin1)
        }
        return nil
    }

    /// Where the language checks look: from a little before the first
    /// non-ASCII byte (everything before it is ASCII, so any point there
    /// starts a character in every candidate) to at most ``sampleBytes``
    /// later, cut after a space or line break, which no candidate uses
    /// inside a character.
    private static func sampleRange(_ b: UnsafeBufferPointer<UInt8>) -> Range<Int>? {
        guard let first = b.firstIndex(where: { $0 >= 0x80 }) else { return nil }
        let start = max(0, first - 256)
        let limit = start + sampleBytes
        guard limit < b.count else { return start..<b.count }
        var end = limit
        let floor = max(first + 1, limit - (64 << 10))
        while end > floor, ![0x0A, 0x0D, 0x20].contains(b[end - 1]) { end -= 1 }
        return end > floor ? start..<end : start..<b.count
    }

    /// Whether every byte fits the encoding's multibyte grammar.
    private static func matches(_ grammar: Grammar, _ b: UnsafeBufferPointer<UInt8>) -> Bool {
        let n = b.count
        var i = 0
        while i < n {
            let c = b[i]
            if c < 0x80 { i += 1; continue }
            switch grammar {
            case .shiftJIS:
                if (0xA1...0xDF).contains(c) { i += 1; continue }
                guard (0x81...0x9F).contains(c) || (0xE0...0xFC).contains(c), i + 1 < n else { return false }
                let t = b[i + 1]
                guard (0x40...0x7E).contains(t) || (0x80...0xFC).contains(t) else { return false }
                i += 2
            case .eucJP:
                if c == 0x8E {
                    guard i + 1 < n, (0xA1...0xDF).contains(b[i + 1]) else { return false }
                    i += 2
                } else if c == 0x8F {
                    guard i + 2 < n, (0xA1...0xFE).contains(b[i + 1]), (0xA1...0xFE).contains(b[i + 2]) else { return false }
                    i += 3
                } else {
                    guard (0xA1...0xFE).contains(c), i + 1 < n, (0xA1...0xFE).contains(b[i + 1]) else { return false }
                    i += 2
                }
            case .gb18030:
                guard (0x81...0xFE).contains(c), i + 1 < n else { return false }
                let t = b[i + 1]
                if (0x40...0x7E).contains(t) || (0x80...0xFE).contains(t) {
                    i += 2
                } else if (0x30...0x39).contains(t), i + 3 < n,
                          (0x81...0xFE).contains(b[i + 2]), (0x30...0x39).contains(b[i + 3]) {
                    i += 4
                } else {
                    return false
                }
            case .big5:
                guard (0xA1...0xF9).contains(c), i + 1 < n else { return false }
                let t = b[i + 1]
                guard (0x40...0x7E).contains(t) || (0xA1...0xFE).contains(t) else { return false }
                i += 2
            case .korean:
                guard (0x81...0xFE).contains(c), i + 1 < n else { return false }
                let t = b[i + 1]
                guard (0x41...0x5A).contains(t) || (0x61...0x7A).contains(t) || (0x81...0xFE).contains(t) else { return false }
                i += 2
            }
        }
        return true
    }

    /// Symbols and punctuation every CJK encoding shares, which say nothing
    /// about which one a file is in.
    private static func isNeutral(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x80...0xBF, 0x2000...0x206F, 0x3000...0x303F, 0xFF00...0xFF65: true
        default: false
        }
    }

    /// The share of the sample's CJK characters that are the script's
    /// common ones: full-width kana for Japanese, frequent hanzi for
    /// Chinese, frequent syllables for Korean. Zero when the characters
    /// stand alone among ASCII, as accented letters do, rather than in runs.
    private static func cjkScore(_ text: String, script: Script) -> Double {
        let scalars = Array(text.unicodeScalars)
        var content = 0
        var common = 0
        var adjacent = 0
        for (i, scalar) in scalars.enumerated() where scalar.value >= 0x80 && !isNeutral(scalar) {
            content += 1
            let isCommon = switch script {
            case .japanese: (0x3041...0x30FA).contains(scalar.value)
            case .chinese: commonHanzi.contains(scalar)
            case .korean: commonHangul.contains(scalar)
            }
            if isCommon { common += 1 }
            if (i > 0 && scalars[i - 1].value >= 0x80) || (i + 1 < scalars.count && scalars[i + 1].value >= 0x80) {
                adjacent += 1
            }
        }
        guard content >= 2, adjacent * 2 >= content else { return 0 }
        return Double(common) / Double(content)
    }

    private static func isArabic(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x0600...0x06FF, 0x0750...0x077F, 0xFB50...0xFDFF, 0xFE70...0xFEFF: true
        default: false
        }
    }

    /// The share of the sample's non-ASCII characters (punctuation aside)
    /// that are Arabic with no Latin letter beside them. A Latin or Cyrillic
    /// file read as Arabic puts Arabic letters among Latin ones.
    private static func arabicScore(_ text: String) -> Double {
        let scalars = Array(text.unicodeScalars)
        var content = 0
        var arabic = 0
        for (i, scalar) in scalars.enumerated() where scalar.value >= 0xC0 && !(0x2000...0x206F).contains(scalar.value) {
            content += 1
            guard isArabic(scalar) else { continue }
            let neighbors = [i > 0 ? scalars[i - 1] : nil, i + 1 < scalars.count ? scalars[i + 1] : nil]
            let besideLatin = neighbors.contains { neighbor in
                guard let neighbor else { return false }
                return neighbor.properties.isAlphabetic && !isArabic(neighbor)
            }
            if !besideLatin { arabic += 1 }
        }
        guard arabic >= 2 else { return 0 }
        return Double(arabic) / Double(content)
    }

    /// Marks that sit between letters in ordinary Latin text.
    private static let betweenLetters: Set<Unicode.Scalar> = [
        "\u{2019}", "\u{2018}", "\u{2010}", "\u{2011}", "\u{2013}", "\u{2014}", "\u{00B7}", "\u{00B4}", "\u{00AD}",
    ]

    /// How many of the sample's non-ASCII characters look wrong for Latin
    /// text, of how many: C1 controls, modifier letters, three or more
    /// accented letters in a row (Cyrillic or Greek read as Latin), a
    /// capital after a lowercase letter or a lowercase letter before an
    /// ASCII capital (`donÕt`, `ìHello`), or a symbol between letters.
    private static func latinOddities(_ text: String) -> (odd: Int, nonASCII: Int) {
        let scalars = Array(text.unicodeScalars)
        func isLetter(_ i: Int) -> Bool {
            scalars.indices.contains(i) && scalars[i].properties.isAlphabetic
        }
        func isAccentedLetter(_ i: Int) -> Bool {
            isLetter(i) && scalars[i].value >= 0x80
        }
        var odd = 0
        var nonASCII = 0
        for (i, scalar) in scalars.enumerated() where scalar.value >= 0x80 {
            nonASCII += 1
            let properties = scalar.properties
            if (0x80...0x9F).contains(scalar.value) || properties.generalCategory == .modifierLetter {
                odd += 1
            } else if properties.isAlphabetic {
                var run = 1
                var k = i - 1
                while isAccentedLetter(k) { run += 1; k -= 1 }
                k = i + 1
                while isAccentedLetter(k) { run += 1; k += 1 }
                if run >= 3
                    || (properties.isUppercase && isLetter(i - 1) && scalars[i - 1].properties.isLowercase)
                    || (properties.isLowercase && i + 1 < scalars.count && scalars[i + 1].isASCII
                        && scalars[i + 1].properties.isUppercase) {
                    odd += 1
                }
            } else if isLetter(i - 1), isLetter(i + 1), !betweenLetters.contains(scalar) {
                odd += 1
            }
        }
        return (odd, nonASCII)
    }

    /// Frequent Chinese characters, simplified and traditional. They make
    /// up over half of ordinary text; a wrong decoding hits them rarely.
    private static let commonHanzi = Set((
        "的一是不了在人有我他这个们中来上大为和国地到以说时要就出会可也你对生能而子那得于着下自之年过发后作里用道行所然家种事成方多经么去法学如都同现当没动面起看定天分还进好小部其些主样理心她本前开但因只从想实日军者意无力它与长把机十民第公此已工使情明性知全三又关点正业外将两高间由问很最重并物手应战向头文体政美相见被利什二等产或新己制身果加西月话合回特代内信表化老给世位次度门任常先海通教儿原东声提立及比员解水名真论处走义各入几口认条平系气题活更别打女变四神总何电数安少报才结反受目太量再感建务做接必场件计管期市直资命山金指许统区保至队形社便空决治展马科司五基眼书非则听白却界达光放强即像难且权思王完设式色路记南品住告类求据程北边死张该交规万取望觉术领共确传师观清今切院让识候带导争运笑飞风步改收根干造言联持组每习校知识容活常非"
        + "這個們來為國對說時會過發後裡經麼學現當沒動進還樣開從實點業將兩間問頭體應戰見無與長機產種東話給門員義認條題別變總電數報結書聽卻強難權處氣論傳師觀讓識帶導爭運飛風幹聯組張該規萬覺術領確記類據邊設達統區隊許資計場務內習"
    ).unicodeScalars)

    /// Frequent Korean syllables.
    private static let commonHangul = Set((
        "이다는의에하고을가를기한지서리로사대도자아나수어일인스정시해들전게국적구상만주부생그장제있라거으것니소우보문여비화성동마원경신무오내연공히미세요위계중된할때과습었했없은와면터러운개회금학년분발실물방저말각결출영선안너던되려야까데처음같모진두번째날집왔용래님배많늘우리요말씀셨"
    ).unicodeScalars)
}
