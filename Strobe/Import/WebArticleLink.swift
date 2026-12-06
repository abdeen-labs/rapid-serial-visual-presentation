import Foundation
internal import UniformTypeIdentifiers

/// Reads a web address out of what someone typed or pasted, for Add
/// Article (``AddArticleView``).
///
/// Takes a bare address (`example.com/story`, given HTTPS), a full one, or
/// a sentence or several lines with a link in them. Hosts in other scripts
/// (`مثال.إختبار`) become their ASCII form, and anything else outside ASCII
/// is percent-encoded, so the result loads in a web view and a URL session
/// alike.
nonisolated enum WebArticleLink {
    /// The web address in `text`, or nil when it holds none.
    static func url(from text: String) -> URL? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if !trimmed.contains(where: \.isWhitespace), let url = url(fromToken: trimmed) {
            return url
        }
        return firstLink(in: trimmed)
    }

    /// What two addresses for the same page have in common: the host
    /// without `www.`, the path without a trailing slash, and the query.
    /// The scheme, port, and fragment don't count.
    static func matchKey(for url: URL) -> String? {
        guard var host = url.host(percentEncoded: true)?.lowercased(), !host.isEmpty else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        var path = url.path(percentEncoded: true)
        while path.hasSuffix("/") { path.removeLast() }
        let query = url.query(percentEncoded: true) ?? ""
        return host + path + (query.isEmpty ? "" : "?" + query)
    }

    // MARK: - Files

    /// The name to save a file the link led to under, so the importer reads
    /// it by its extension: the name the server suggested, or else the
    /// link's last path component, given the extension its MIME type calls
    /// for when it lacks one Strobe reads. Nil when it isn't a file Strobe
    /// imports.
    static func importableFileName(suggested: String?, url: URL?, mimeType: String?) -> String? {
        let candidates = [suggested, url?.lastPathComponent]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .map { $0.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") }
            .filter { !$0.isEmpty && $0 != "-" && !$0.hasPrefix(".") }
        let base = candidates.first ?? "Download"
        if isImportable(base) { return base }
        // A name without a fitting extension, such as `download?id=3`: the
        // MIME type says what the file is.
        if let mimeType,
           let type = UTType(mimeType: mimeType),
           DocumentImportPipeline.supportedContentTypes.contains(where: { type.conforms(to: $0) }),
           let ext = type.preferredFilenameExtension {
            let named = base + "." + ext
            if isImportable(named) { return named }
        }
        return candidates.dropFirst().first(where: isImportable)
    }

    /// Whether a link to something that isn't a page is worth downloading:
    /// a type Strobe imports, or a generic one whose real type only the
    /// downloaded file's name can tell.
    static func mayBeImportable(url: URL?, mimeType: String) -> Bool {
        genericMIMETypes.contains(mimeType.lowercased())
            || importableFileName(suggested: nil, url: url, mimeType: mimeType) != nil
    }

    private static let genericMIMETypes: Set<String> = [
        "application/octet-stream", "binary/octet-stream", "application/download",
        "application/x-download", "application/force-download",
    ]

    private static func isImportable(_ fileName: String) -> Bool {
        DocumentImportPipeline.resolveSourceType(for: URL(fileURLWithPath: fileName)) != .unknown
    }

    // MARK: - Parsing

    /// A link found by the system's data detector, for text that's more
    /// than an address.
    private static func firstLink(in text: String) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let scheme = match.url?.scheme?.lowercased(), scheme == "http" || scheme == "https",
                  let range = Range(match.range, in: text),
                  let url = url(fromToken: String(text[range])) else { continue }
            return url
        }
        return nil
    }

    /// `token`, a run of text with no whitespace, as a web address.
    private static func url(fromToken token: String) -> URL? {
        var token = Substring(token)
        stripWrapping(&token)
        let lowercased = token.lowercased()
        let scheme: String
        let rest: Substring
        if lowercased.hasPrefix("https://") {
            scheme = "https"
            rest = token.dropFirst(8)
        } else if lowercased.hasPrefix("http://") {
            scheme = "http"
            rest = token.dropFirst(7)
        } else if token.hasPrefix("//") {
            scheme = "https"
            rest = token.dropFirst(2)
        } else if token.contains("://") {
            // Another scheme, such as `ftp://`.
            return nil
        } else {
            scheme = "https"
            rest = token
        }

        let authorityEnd = rest.firstIndex(where: { "/?#".contains($0) }) ?? rest.endIndex
        guard let authority = self.authority(rest[..<authorityEnd]) else { return nil }
        guard let tail = String(rest[authorityEnd...]).addingPercentEncoding(withAllowedCharacters: tailAllowed) else { return nil }
        guard let url = URL(string: "\(scheme)://\(authority)\(tail)"),
              url.host()?.isEmpty == false else { return nil }
        return url
    }

    /// Takes off what wraps a pasted address: angle brackets, quotes, or
    /// parentheses around it, and a sentence's punctuation after it.
    private static func stripWrapping(_ token: inout Substring) {
        let pairs: [Character: Character] = ["<": ">", "\"": "\"", "'": "'", "\u{201C}": "\u{201D}", "\u{2018}": "\u{2019}", "(": ")", "\u{AB}": "\u{BB}", "[": "]"]
        while token.count >= 2, let first = token.first, let close = pairs[first], token.last == close {
            token = token.dropFirst().dropLast()
        }
        while let last = token.last {
            if ".,;:!?\u{201D}\u{2019}\"'>".contains(last) {
                token = token.dropLast()
            } else if last == ")", token.filter({ $0 == "(" }).count < token.filter({ $0 == ")" }).count {
                token = token.dropLast()
            } else {
                break
            }
        }
        while let first = token.first, "<(\"'\u{201C}\u{2018}".contains(first) {
            token = token.dropFirst()
        }
    }

    /// A URL's authority in ASCII: the host, by its labels, and any port.
    /// Nil for user info, a malformed port, or a host that isn't a domain
    /// name or IP address.
    private static func authority(_ authority: Substring) -> String? {
        guard !authority.isEmpty, !authority.contains("@") else { return nil }
        var host = authority
        var port: Substring?
        if authority.hasPrefix("[") {
            // An IPv6 address.
            guard let close = authority.firstIndex(of: "]") else { return nil }
            host = authority[...close]
            let after = authority[authority.index(after: close)...]
            if !after.isEmpty {
                guard after.hasPrefix(":") else { return nil }
                port = after.dropFirst()
            }
        } else if let colon = authority.lastIndex(of: ":") {
            host = authority[..<colon]
            port = authority[authority.index(after: colon)...]
        }
        if let port {
            guard !port.isEmpty, port.count <= 5, port.allSatisfy({ $0.isASCII && $0.isNumber }), let number = Int(port),
                  (1...65_535).contains(number) else { return nil }
        }
        let asciiHost: String
        if host.hasPrefix("[") {
            asciiHost = String(host)
        } else {
            guard let domain = asciiDomain(host) else { return nil }
            asciiHost = domain
        }
        return asciiHost + (port.map { ":" + $0 } ?? "")
    }

    /// `host` in ASCII, each label in another script as punycode, or nil
    /// when it isn't a domain name with a top-level domain or an IPv4
    /// address.
    static func asciiDomain(_ host: Substring) -> String? {
        var host = host
        if host.hasSuffix(".") { host = host.dropLast() }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return nil }
        var asciiLabels: [String] = []
        for label in labels {
            let normalized = String(label).precomposedStringWithCanonicalMapping.lowercased()
            guard !normalized.isEmpty else { return nil }
            let ascii: String
            if normalized.allSatisfy(\.isASCII) {
                guard normalized.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) else { return nil }
                ascii = normalized
            } else {
                guard normalized.allSatisfy({ !$0.isWhitespace && !"/\\?#%@:".contains($0) }),
                      let encoded = punycode(normalized) else { return nil }
                ascii = "xn--" + encoded
            }
            guard ascii.count <= 63 else { return nil }
            asciiLabels.append(ascii)
        }
        let isIPv4 = asciiLabels.count == 4 && asciiLabels.allSatisfy { label in
            label.allSatisfy(\.isNumber) && (Int(label).map { $0 <= 255 } ?? false)
        }
        let topLevel = asciiLabels[asciiLabels.count - 1]
        let hasTopLevelDomain = topLevel.hasPrefix("xn--")
            || (topLevel.count >= 2 && topLevel.allSatisfy(\.isLetter))
        guard isIPv4 || hasTopLevelDomain else { return nil }
        return asciiLabels.joined(separator: ".")
    }

    /// Path, query, and fragment characters left as they are; the rest is
    /// percent-encoded. `%` stays, so an address already encoded isn't
    /// encoded twice.
    private static let tailAllowed = CharacterSet.urlQueryAllowed
        .union(.urlFragmentAllowed)
        .union(CharacterSet(charactersIn: "#%"))

    /// The Punycode encoding of `label` (RFC 3492), without the `xn--`
    /// prefix.
    static func punycode(_ label: String) -> String? {
        let base = 36, tMin = 1, tMax = 26
        let scalars = label.unicodeScalars.map { Int($0.value) }
        var output = String(label.unicodeScalars.filter(\.isASCII))
        let basicCount = output.unicodeScalars.count
        var handled = basicCount
        if basicCount > 0 { output.append("-") }

        func digit(_ value: Int) -> Character {
            Character(UnicodeScalar(UInt8(value < 26 ? 97 + value : 22 + value)))
        }
        func adapt(_ delta: Int, points: Int, isFirst: Bool) -> Int {
            var delta = isFirst ? delta / 700 : delta / 2
            delta += delta / points
            var k = 0
            while delta > ((base - tMin) * tMax) / 2 {
                delta /= base - tMin
                k += base
            }
            return k + (base - tMin + 1) * delta / (delta + 38)
        }

        var n = 128
        var delta = 0
        var bias = 72
        while handled < scalars.count {
            guard let next = scalars.filter({ $0 >= n }).min() else { return nil }
            delta += (next - n) * (handled + 1)
            n = next
            for scalar in scalars {
                if scalar < n { delta += 1 }
                guard scalar == n else { continue }
                var q = delta
                var k = base
                while true {
                    let t = k <= bias ? tMin : (k >= bias + tMax ? tMax : k - bias)
                    if q < t { break }
                    output.append(digit(t + (q - t) % (base - t)))
                    q = (q - t) / (base - t)
                    k += base
                }
                output.append(digit(q))
                bias = adapt(delta, points: handled + 1, isFirst: handled == basicCount)
                delta = 0
                handled += 1
            }
            delta += 1
            n += 1
        }
        return output
    }
}
