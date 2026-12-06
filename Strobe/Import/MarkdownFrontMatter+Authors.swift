import Foundation

/// The authors front matter names, as written: the top-level `author` or
/// `authors` key as a string, a list of strings, or a mapping (or a list of
/// mappings) with a `name`, as Jekyll, Hugo, Quarto, and Pandoc write them;
/// in TOML also the `[author]` and `[[authors]]` tables. A mapping without a
/// `name` gives its `literal`, or its `given` and `family` names (CSL).
/// ``AuthorNames`` then cleans and joins them.
nonisolated extension MarkdownFrontMatter {

    /// The names in a front matter block's lines, in order; empty when it
    /// names none.
    static func authors(in lines: [String], syntax: Syntax) -> [String] {
        switch syntax {
        case .yaml: yamlAuthors(lines)
        case .toml: tomlAuthors(lines)
        }
    }

    // MARK: - YAML

    private static let yamlAuthorKey = try! NSRegularExpression(
        pattern: #"^(?:authors?|"authors?"|'authors?')\s*:(.*)$"#, options: [.caseInsensitive]
    )

    private static func yamlAuthors(_ lines: [String]) -> [String] {
        for (index, line) in lines.enumerated() {
            guard let value = capture(yamlAuthorKey, in: line) else { continue }
            // What belongs to the key: indented lines, and a sequence's items
            // at the top level (`authors:` then `- Jane Doe`).
            let below = lines[(index + 1)...]
                .prefix { $0.first?.isWhitespace == true || $0 == "-" || $0.hasPrefix("- ") || isBlank($0) }
                .filter { !isBlank($0) }
            let names: [String]
            if value.isEmpty || value.hasPrefix("#") {
                names = yamlBlockNames(Array(below))
            } else if value.hasPrefix("[") {
                names = flowSequenceNames(([value] + below.map(trimmed)).joined(separator: " "))
            } else if value.hasPrefix("{") {
                names = flowMappingName(value).map { [$0] } ?? []
            } else {
                names = yamlString(value, continuation: below.map(trimmed)).map { [$0] } ?? []
            }
            if !names.isEmpty { return names }
        }
        return []
    }

    /// The names in a block under the key: a sequence of names or of
    /// mappings, or one mapping.
    private static func yamlBlockNames(_ lines: [String]) -> [String] {
        guard let first = lines.first else { return [] }
        guard isSequenceItem(trimmed(first)) else {
            return mappingName(lines.map(trimmed), syntax: .yaml).map { [$0] } ?? []
        }
        // Each item: its first line after the dash, then its more indented
        // lines.
        let indent = first.prefix { $0.isWhitespace }.count
        var items: [[String]] = []
        for line in lines {
            let text = trimmed(line)
            if line.prefix(while: { $0.isWhitespace }).count == indent, isSequenceItem(text) {
                items.append([String(text.dropFirst()).trimmingCharacters(in: .whitespaces)])
            } else if !items.isEmpty {
                items[items.count - 1].append(text)
            }
        }
        return items.compactMap { item in
            guard let head = item.first else { return nil }
            if head.hasPrefix("{") { return flowMappingName(head) }
            if head.isEmpty || matches(yamlKey, head) {
                return mappingName(item.filter { !$0.isEmpty }, syntax: .yaml)
            }
            return yamlString(head, continuation: [])
        }
    }

    private static func isSequenceItem(_ text: String) -> Bool {
        text == "-" || text.hasPrefix("- ")
    }

    // MARK: - TOML

    private static let tomlAuthorKey = try! NSRegularExpression(
        pattern: #"^(?:authors?|"authors?"|'authors?')\s*=(.*)$"#, options: [.caseInsensitive]
    )
    private static let tomlAuthorTable = try! NSRegularExpression(
        pattern: #"^\[\[?\s*["']?authors?["']?\s*\]\]?\s*(?:#.*)?$"#, options: [.caseInsensitive]
    )

    private static func tomlAuthors(_ lines: [String]) -> [String] {
        var names: [String] = []
        // The `[author]` or `[[authors]]` table being read.
        var table: [String]?
        var inTables = false
        var index = 0
        while index < lines.count {
            let line = trimmed(lines[index])
            index += 1
            if line.hasPrefix("[") {
                if let table, let name = mappingName(table, syntax: .toml) { names.append(name) }
                inTables = true
                table = matches(tomlAuthorTable, line) ? [] : nil
                continue
            }
            if table != nil {
                table?.append(line)
                continue
            }
            // Keys after a table header belong to that table.
            guard !inTables, let value = capture(tomlAuthorKey, in: line) else { continue }
            guard value.hasPrefix("[") else {
                return tomlString(value).map { [$0] } ?? []
            }
            // An array can run over several lines.
            var array = value
            while flowParts(array) == nil, index < lines.count {
                array += " " + trimmed(lines[index])
                index += 1
            }
            return flowSequenceNames(array)
        }
        if let table, let name = mappingName(table, syntax: .toml) { names.append(name) }
        return names
    }

    // MARK: - Flow collections

    /// The names in `[A, "B", {name: C}]`, YAML or TOML.
    private static func flowSequenceNames(_ text: String) -> [String] {
        (flowParts(text) ?? []).compactMap { item in
            item.hasPrefix("{") ? flowMappingName(item) : flowScalar(item)
        }
    }

    /// The name in `{name: A, url: …}` or `{ name = "A" }`.
    private static func flowMappingName(_ text: String) -> String? {
        mappingName(flowParts(text) ?? [], syntax: nil)
    }

    /// The parts of the bracketed or braced collection `text` opens with,
    /// split at commas outside quotes and nested collections, and trimmed.
    /// Nil when it never closes.
    static func flowParts(_ text: String) -> [String]? {
        guard let open = text.first, open == "[" || open == "{" else { return nil }
        var parts: [String] = []
        var current = ""
        var depth = 0
        var quote: Character?
        var escaped = false
        func finish() {
            let part = current.trimmingCharacters(in: .whitespaces)
            if !part.isEmpty { parts.append(part) }
            current = ""
        }
        for character in text {
            if let open = quote {
                current.append(character)
                if escaped {
                    escaped = false
                } else if character == "\\", open == "\"" {
                    escaped = true
                } else if character == open {
                    quote = nil
                }
                continue
            }
            switch character {
            case "\"", "'":
                quote = character
                current.append(character)
            case "[", "{":
                depth += 1
                if depth > 1 { current.append(character) }
            case "]", "}":
                depth -= 1
                if depth == 0 {
                    finish()
                    return parts
                }
                current.append(character)
            case "," where depth == 1:
                finish()
            default:
                current.append(character)
            }
        }
        return nil
    }

    /// A quoted or plain scalar in a flow collection.
    private static func flowScalar(_ item: String) -> String? {
        let value: String?
        if item.hasPrefix("\"") {
            value = doubleQuoted(item)
        } else if item.hasPrefix("'") {
            value = singleQuoted(item)
        } else {
            value = item.range(of: " #").map { String(item[..<$0.lowerBound]) } ?? item
        }
        return value.map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
    }

    // MARK: - Mappings

    private static let mappingEntry = try! NSRegularExpression(
        pattern: #"^("[^"]*"|'[^']*'|[A-Za-z0-9_-]+)\s*[:=](.*)$"#
    )

    /// The name a mapping's entries give (`key: value` or `key = value`):
    /// its `name`, its `literal`, or its `given` and `family` names. A nil
    /// `syntax` reads flow-collection values, quoted or plain.
    private static func mappingName(_ entries: [String], syntax: Syntax?) -> String? {
        var values: [String: String] = [:]
        for entry in entries {
            let source = entry as NSString
            guard let match = mappingEntry.firstMatch(in: entry, range: NSRange(location: 0, length: source.length)) else {
                continue
            }
            let key = source.substring(with: match.range(at: 1))
                .trimmingCharacters(in: CharacterSet(charactersIn: "\"'")).lowercased()
            let raw = source.substring(with: match.range(at: 2)).trimmingCharacters(in: .whitespaces)
            let value: String? = switch syntax {
            case .yaml: yamlString(raw, continuation: [])
            case .toml: tomlString(raw)
            case nil: flowScalar(raw)
            }
            if values[key] == nil, let value, !value.trimmingCharacters(in: .whitespaces).isEmpty {
                values[key] = value
            }
        }
        if let name = values["name"] ?? values["literal"] { return name }
        let parts = [values["given"], values["family"]].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    // MARK: - Helpers

    private static func capture(_ pattern: NSRegularExpression, in line: String) -> String? {
        let source = line as NSString
        guard let match = pattern.firstMatch(in: line, range: NSRange(location: 0, length: source.length)) else {
            return nil
        }
        return source.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespaces)
    }

    private static func trimmed(_ line: String) -> String {
        line.trimmingCharacters(in: .whitespaces)
    }

    private static func isBlank(_ line: String) -> Bool {
        let text = trimmed(line)
        return text.isEmpty || text.hasPrefix("#")
    }
}
