import Foundation
import NaturalLanguage

/// Assigns a cognitive complexity score (0.0–1.0) to each word in an array.
///
/// Scores reflect how much processing time a reader needs for each word.
/// Function words like "the" and "is" score low; rare vocabulary, proper nouns,
/// and words with digits or mixed case score high. The scores are used by
/// ``RSVPEngine`` to modulate per-word display duration.
enum WordComplexityAnalyzer {

    /// Minimum word count before splitting tagging & scoring across CPU cores.
    private nonisolated static let parallelThreshold = 2_000
    /// Target chunk size when tagging in parallel. Small enough to avoid
    /// NLTagger's super-linear slowdown on book-length strings and give good
    /// multi-core load balancing, large enough to amortize tagger setup.
    private nonisolated static let targetChunkWords = 2_500

    /// Analyzes an array of words and returns a parallel array of complexity scores.
    /// - Parameter words: The tokenized word array (same format stored in ``WordStorage``).
    /// - Returns: A `[Float]` array of the same length, each value in 0.0…1.0.
    nonisolated static func analyzeComplexity(_ words: [String]) -> [Float] {
        guard !words.isEmpty else { return [] }

        if words.count < parallelThreshold {
            let (lexicalTags, entityTags) = tagChunk(words[...]) { Task.isCancelled }
            var scores = [Float](repeating: 0.5, count: words.count)
            scoreChunk(
                words: words[...],
                lexicalTags: lexicalTags,
                entityTags: entityTags,
                into: &scores,
                destinationOffset: 0
            ) { Task.isCancelled }
            return scores
        }

        let ranges = sentenceAlignedChunks(for: words, targetSize: targetChunkWords)
        let chunkResults = UnsafeMutablePointer<[Float]>.allocate(capacity: ranges.count)
        chunkResults.initialize(repeating: [], count: ranges.count)
        defer {
            chunkResults.deinitialize(count: ranges.count)
            chunkResults.deallocate()
        }

        withUnsafeCurrentTask { currentTask in
            // UnsafeCurrentTask.isCancelled is thread-safe to read from GCD workers.
            nonisolated(unsafe) let task = currentTask
            nonisolated(unsafe) let results = chunkResults
            let isCancelled: @Sendable () -> Bool = { task?.isCancelled ?? false }

            DispatchQueue.concurrentPerform(iterations: ranges.count) { chunkIndex in
                guard !isCancelled() else { return }
                let range = ranges[chunkIndex]
                let slice = words[range]
                let (lexicalTags, entityTags) = tagChunk(slice, isCancelled: isCancelled)
                guard !isCancelled() else { return }
                var localScores = [Float](repeating: 0.5, count: range.count)
                scoreChunk(
                    words: slice,
                    lexicalTags: lexicalTags,
                    entityTags: entityTags,
                    into: &localScores,
                    destinationOffset: 0,
                    isCancelled: isCancelled
                )
                results[chunkIndex] = localScores
            }
        }

        var scores = [Float](repeating: 0.5, count: words.count)
        var offset = 0
        for chunkIndex in 0..<ranges.count {
            let local = chunkResults[chunkIndex]
            let count = ranges[chunkIndex].count
            if local.count == count {
                scores.replaceSubrange(offset..<(offset + count), with: local)
            }
            offset += count
        }
        return scores
    }

    // MARK: - NLTagger

    /// Tags the full text with both lexical classes and named entities.
    ///
    /// Tagger tokens are mapped back to entries of `words` by UTF-8 byte offset:
    /// NLTagger splits tokens the app's tokenizer keeps whole (e.g. the
    /// contraction "doesn't" becomes two tagger tokens), so counting
    /// tokens would shift the alignment of every subsequent word. Each word
    /// keeps the tag of its first contained token.
    internal nonisolated static func tagText(
        words: [String]
    ) -> (lexical: [NLTag?], entity: [NLTag?]) {
        guard !words.isEmpty else { return ([], []) }
        if words.count < parallelThreshold {
            return tagChunk(words[...]) { Task.isCancelled }
        }

        let ranges = sentenceAlignedChunks(for: words, targetSize: targetChunkWords)
        let chunkLexical = UnsafeMutablePointer<[NLTag?]>.allocate(capacity: ranges.count)
        let chunkEntity = UnsafeMutablePointer<[NLTag?]>.allocate(capacity: ranges.count)
        chunkLexical.initialize(repeating: [], count: ranges.count)
        chunkEntity.initialize(repeating: [], count: ranges.count)
        defer {
            chunkLexical.deinitialize(count: ranges.count)
            chunkLexical.deallocate()
            chunkEntity.deinitialize(count: ranges.count)
            chunkEntity.deallocate()
        }

        withUnsafeCurrentTask { currentTask in
            nonisolated(unsafe) let task = currentTask
            nonisolated(unsafe) let lexOut = chunkLexical
            nonisolated(unsafe) let entOut = chunkEntity
            let isCancelled: @Sendable () -> Bool = { task?.isCancelled ?? false }

            DispatchQueue.concurrentPerform(iterations: ranges.count) { chunkIndex in
                guard !isCancelled() else { return }
                let (lex, ent) = tagChunk(words[ranges[chunkIndex]], isCancelled: isCancelled)
                lexOut[chunkIndex] = lex
                entOut[chunkIndex] = ent
            }
        }

        var lexicalTags: [NLTag?] = []
        var entityTags: [NLTag?] = []
        lexicalTags.reserveCapacity(words.count)
        entityTags.reserveCapacity(words.count)
        for chunkIndex in 0..<ranges.count {
            let count = ranges[chunkIndex].count
            let lex = chunkLexical[chunkIndex]
            let ent = chunkEntity[chunkIndex]
            if lex.count == count {
                lexicalTags.append(contentsOf: lex)
            } else {
                lexicalTags.append(contentsOf: repeatElement(nil, count: count))
            }
            if ent.count == count {
                entityTags.append(contentsOf: ent)
            } else {
                entityTags.append(contentsOf: repeatElement(nil, count: count))
            }
        }
        return (lexicalTags, entityTags)
    }

    /// Splits `words` into sentence-aligned ranges of roughly `targetSize` words
    /// so each NLTagger chunk starts and ends cleanly on a sentence boundary.
    private nonisolated static func sentenceAlignedChunks(
        for words: [String],
        targetSize: Int
    ) -> [Range<Int>] {
        let total = words.count
        var ranges: [Range<Int>] = []
        ranges.reserveCapacity((total + targetSize - 1) / targetSize)

        var start = 0
        while start < total {
            let idealEnd = min(start + targetSize, total)
            if idealEnd >= total {
                ranges.append(start..<total)
                break
            }
            // Look ahead a short window for a sentence-ending token so NLTagger
            // keeps full sentence context on both sides of the boundary.
            let searchLimit = min(idealEnd + 100, total)
            var split = idealEnd
            for i in idealEnd..<searchLimit {
                if endsSentenceQuick(words[i]) {
                    split = i + 1
                    break
                }
            }
            ranges.append(start..<split)
            start = split
        }
        return ranges
    }

    /// Fast heuristic check for a sentence-ending word used only to pick clean
    /// chunk boundaries for parallel NLTagger work.
    @inline(__always)
    private nonisolated static func endsSentenceQuick(_ word: String) -> Bool {
        let utf8 = word.utf8
        guard let last = utf8.last else { return false }
        if last == 0x2E || last == 0x21 || last == 0x3F { return true } // . ! ?
        if last == 0x22 || last == 0x27 || last == 0x29 || last == 0x5D {
            // Closing quote or bracket after sentence punctuation
            var idx = utf8.index(before: utf8.endIndex)
            while idx > utf8.startIndex {
                idx = utf8.index(before: idx)
                let b = utf8[idx]
                if b == 0x2E || b == 0x21 || b == 0x3F { return true }
                if b != 0x22 && b != 0x27 && b != 0x29 && b != 0x5D { return false }
            }
            return false
        }
        if last >= 0x80 {
            return PunctuationMarks.marks(in: word).contains(.sentenceEnd)
        }
        return false
    }

    /// Tags a single contiguous slice of words using one NLTagger instance.
    /// Maps tag ranges back to word indices using O(1) UTF-8 byte offsets.
    private nonisolated static func tagChunk(
        _ words: ArraySlice<String>,
        isCancelled: () -> Bool
    ) -> (lexical: [NLTag?], entity: [NLTag?]) {
        let count = words.count
        guard count > 0 else { return ([], []) }

        // Precompute exact UTF-8 byte length and each word's start byte offset
        // in O(count) without scanning Unicode scalars. UTF-8 byte offsets
        // never shift across a space separator even when a word starts with a
        // combining mark.
        var wordStarts: [Int] = []
        wordStarts.reserveCapacity(count)
        var totalBytes = 0
        for word in words {
            wordStarts.append(totalBytes)
            totalBytes += word.utf8.count + 1
        }
        let textBytes = max(0, totalBytes - 1)
        var text = String()
        text.reserveCapacity(textBytes)
        var isFirst = true
        for word in words {
            if isFirst {
                isFirst = false
            } else {
                text.append(" ")
            }
            text.append(word)
        }

        let tagger = NLTagger(tagSchemes: [.lexicalClass, .nameType])
        tagger.string = text

        var lexicalTags = [NLTag?](repeating: nil, count: count)
        var entityTags = [NLTag?](repeating: nil, count: count)
        let utf8View = text.utf8
        let startIdx = text.startIndex

        func mapTags(scheme: NLTagScheme, into tags: inout [NLTag?]) {
            var wordIndex = 0
            var tokenCount = 0

            tagger.enumerateTags(
                in: startIdx..<text.endIndex,
                unit: .word,
                scheme: scheme,
                options: [.omitWhitespace, .omitPunctuation]
            ) { tag, range in
                tokenCount += 1
                if tokenCount & 0x3FF == 0, isCancelled() { return false }
                let byteOffset = utf8View.distance(from: startIdx, to: range.lowerBound)
                while wordIndex + 1 < count && byteOffset >= wordStarts[wordIndex + 1] {
                    wordIndex += 1
                }
                if tags[wordIndex] == nil {
                    tags[wordIndex] = tag
                }
                return true
            }
        }

        mapTags(scheme: .lexicalClass, into: &lexicalTags)
        if !isCancelled() {
            mapTags(scheme: .nameType, into: &entityTags)
        }

        return (lexicalTags, entityTags)
    }

    // MARK: - Per-word scoring

    private nonisolated static func scoreChunk(
        words: ArraySlice<String>,
        lexicalTags: [NLTag?],
        entityTags: [NLTag?],
        into scores: inout [Float],
        destinationOffset: Int,
        isCancelled: () -> Bool
    ) {
        let baseIndex = words.startIndex
        for localIndex in 0..<words.count {
            if localIndex & 0x1FFF == 0 && isCancelled() { break }
            let word = words[baseIndex + localIndex]
            let lexicalTag: NLTag? = localIndex < lexicalTags.count ? lexicalTags[localIndex] : nil
            let entityTag: NLTag? = localIndex < entityTags.count ? entityTags[localIndex] : nil
            scores[destinationOffset + localIndex] = scoreWord(
                word,
                lexicalTag: lexicalTag,
                entityTag: entityTag
            )
        }
    }

    /// Lookup table for ASCII punctuation matching `CharacterSet.punctuationCharacters`.
    private nonisolated static let asciiPunctuationTable: [Bool] = (0..<128).map {
        CharacterSet.punctuationCharacters.contains(Unicode.Scalar($0)!)
    }

    /// Maximum byte length of any entry in `commonWords` ("themselves" = 10).
    private nonisolated static let maxCommonWordBytes = 10

    /// Scores a single word without Foundation `NSString` bridging or temporary
    /// allocations on the common ASCII path.
    private nonisolated static func scoreWord(
        _ word: String,
        lexicalTag: NLTag?,
        entityTag: NLTag?
    ) -> Float {
        // Fast pure-ASCII path: handles ~98% of English words with zero allocations.
        var isAllASCII = true
        var hasDigit = false
        var hasHyphen = false
        var letterCount = 0
        var hasUpper = false
        var hasLower = false
        var firstLetterIsLower = false

        let utf8 = word.utf8
        for byte in utf8 {
            if byte >= 0x80 {
                isAllASCII = false
                break
            }
            if byte >= 0x61 && byte <= 0x7A { // a-z
                if letterCount == 0 { firstLetterIsLower = true }
                letterCount += 1
                hasLower = true
            } else if byte >= 0x41 && byte <= 0x5A { // A-Z
                letterCount += 1
                hasUpper = true
            } else if byte >= 0x30 && byte <= 0x39 { // 0-9
                hasDigit = true
            } else if byte == 0x2D { // -
                hasHyphen = true
            }
        }

        if isAllASCII {
            // Trim leading and trailing ASCII punctuation without allocation.
            var start = utf8.startIndex
            var end = utf8.endIndex
            while start < end && asciiPunctuationTable[Int(utf8[start])] {
                utf8.formIndex(after: &start)
            }
            while end > start {
                let prev = utf8.index(before: end)
                if asciiPunctuationTable[Int(utf8[prev])] {
                    end = prev
                } else {
                    break
                }
            }
            let strippedLen = utf8.distance(from: start, to: end)
            guard strippedLen > 0 else { return 0.1 }

            var score: Double = 0

            // 1. Word length (weight 0.15)
            // For pure ASCII, UTF-8 byte count == Character count (except \r\n,
            // which never occurs inside a tokenized word).
            let lengthScore = min(Double(strippedLen) / 12.0, 1.0)
            score += lengthScore * 0.15

            // 2. Lexical class (weight 0.25)
            score += lexicalClassScore(lexicalTag) * 0.25

            // 3. Frequency — common word detection (weight 0.35)
            let isCommon: Bool
            if strippedLen <= maxCommonWordBytes {
                if !hasUpper && start == utf8.startIndex && end == utf8.endIndex {
                    isCommon = commonWords.contains(word)
                } else {
                    // Lowercase ASCII bytes directly without Foundation locale overhead.
                    let lower = String(unsafeUninitializedCapacity: strippedLen) { buffer in
                        var dst = 0
                        var idx = start
                        while idx < end {
                            let b = utf8[idx]
                            buffer[dst] = (b >= 0x41 && b <= 0x5A) ? (b | 0x20) : b
                            dst += 1
                            utf8.formIndex(after: &idx)
                        }
                        return dst
                    }
                    isCommon = commonWords.contains(lower)
                }
            } else {
                isCommon = false
            }
            score += (isCommon ? 0.0 : 0.7) * 0.35

            // 4. Named entity (weight 0.10)
            score += namedEntityScore(entityTag) * 0.10

            // 5. Character composition (weight 0.15)
            var compScore = 0.0
            if hasDigit { compScore += 0.4 }
            if letterCount >= 2 && hasUpper && hasLower && firstLetterIsLower {
                compScore += 0.3
            }
            if hasHyphen { compScore += 0.2 }
            score += min(compScore, 1.0) * 0.15

            return Float(min(max(score, 0), 1))
        }

        // General Unicode path (CJK, accented letters, curly quotes, Arabic, etc.)
        let scalars = word.unicodeScalars
        var start = scalars.startIndex
        var end = scalars.endIndex
        while start < end && isPunctuationScalar(scalars[start]) {
            scalars.formIndex(after: &start)
        }
        while end > start {
            let prev = scalars.index(before: end)
            if isPunctuationScalar(scalars[prev]) {
                end = prev
            } else {
                break
            }
        }
        guard start < end else { return 0.1 }
        let stripped = word[start..<end]

        if isCJKDominant(stripped) {
            return cjkComplexity(stripped)
        }

        var score: Double = 0

        // 1. Word length (weight 0.15)
        let lengthScore = min(Double(stripped.count) / 12.0, 1.0)
        score += lengthScore * 0.15

        // 2. Lexical class (weight 0.25)
        score += lexicalClassScore(lexicalTag) * 0.25

        // 3. Frequency — common word detection (weight 0.35)
        // All commonWords are ASCII ≤10 bytes; check before lowercasing.
        let isCommon: Bool
        if stripped.utf8.count <= maxCommonWordBytes && stripped.utf8.allSatisfy({ $0 < 0x80 }) {
            isCommon = commonWords.contains(stripped.lowercased())
        } else {
            isCommon = false
        }
        score += (isCommon ? 0.0 : 0.7) * 0.35

        // 4. Named entity (weight 0.10)
        score += namedEntityScore(entityTag) * 0.10

        // 5. Character composition (weight 0.15)
        score += characterCompositionScoreUnicode(word) * 0.15

        return Float(min(max(score, 0), 1))
    }

    @inline(__always)
    private nonisolated static func isPunctuationScalar(_ scalar: Unicode.Scalar) -> Bool {
        if scalar.value < 128 {
            return asciiPunctuationTable[Int(scalar.value)]
        }
        return CharacterSet.punctuationCharacters.contains(scalar)
    }

    private nonisolated static func isCJKDominant(_ word: Substring) -> Bool {
        var cjkCount = 0
        var totalCount = 0
        for scalar in word.unicodeScalars {
            totalCount += 1
            if CJKUtilities.isCJK(scalar) { cjkCount += 1 }
        }
        return totalCount > 0 && cjkCount > totalCount / 2
    }

    // MARK: - Scoring helpers

    /// Maps an NLTag lexical class to a cognitive load score (0.0–1.0).
    private nonisolated static func lexicalClassScore(_ tag: NLTag?) -> Double {
        guard let tag else { return 0.5 }
        switch tag {
        case .determiner, .particle, .preposition, .conjunction:
            return 0.05  // function words — near-automatic processing
        case .pronoun:
            return 0.15
        case .verb:
            return 0.45
        case .noun:
            return 0.55
        case .adjective:
            return 0.50
        case .adverb:
            return 0.45
        case .number:
            return 0.60
        case .interjection:
            return 0.30
        default:
            return 0.65  // unknown/other — likely domain-specific
        }
    }

    /// Maps an NLTag name type to a score (0.0–1.0).
    private nonisolated static func namedEntityScore(_ tag: NLTag?) -> Double {
        guard let tag else { return 0.3 }
        switch tag {
        case .personalName:
            return 0.6
        case .placeName:
            return 0.5
        case .organizationName:
            return 0.7
        default:
            return 0.3
        }
    }

    /// Scores Unicode words with unusual character composition higher without
    /// intermediate filtered string allocations.
    private nonisolated static func characterCompositionScoreUnicode(_ word: String) -> Double {
        var score = 0.0

        var hasDigit = false
        var hasHyphen = false
        for scalar in word.unicodeScalars {
            if !hasDigit && scalar.properties.numericType != nil { hasDigit = true }
            if !hasHyphen && scalar.value == 0x2D { hasHyphen = true }
            if hasDigit && hasHyphen { break }
        }
        if hasDigit { score += 0.4 }

        // Mixed case like "iPhone", "APIs", "NATO"
        var letterCount = 0
        var hasUpper = false
        var hasLower = false
        var firstLetterIsLower = false
        for char in word where char.isLetter {
            if letterCount == 0 { firstLetterIsLower = char.isLowercase }
            letterCount += 1
            if char.isUppercase { hasUpper = true }
            if char.isLowercase { hasLower = true }
        }
        if letterCount >= 2 && hasUpper && hasLower && firstLetterIsLower {
            score += 0.3  // camelCase like "iPhone"
        }

        if hasHyphen { score += 0.2 }

        return min(score, 1.0)
    }

    /// Simplified complexity for CJK characters (length-based since NLTagger
    /// lexical class tagging is less informative for CJK tokens).
    private nonisolated static func cjkComplexity(_ word: Substring) -> Float {
        // CJK words are typically 1-4 characters; longer = more complex
        let length = word.count
        switch length {
        case 1: return 0.35
        case 2: return 0.45
        case 3: return 0.55
        default: return 0.65
        }
    }

    // MARK: - Common words

    /// The ~300 most frequent English words. Words in this set get minimal
    /// display time since readers process them almost automatically.
    private nonisolated static let commonWords: Set<String> = [
        // Articles & determiners
        "a", "an", "the", "this", "that", "these", "those", "my", "your", "his",
        "her", "its", "our", "their", "some", "any", "no", "every", "each", "all",
        "both", "few", "more", "most", "other", "such",
        // Pronouns
        "i", "me", "we", "us", "you", "he", "him", "she", "it", "they", "them",
        "who", "whom", "what", "which", "myself", "yourself", "himself", "herself",
        "itself", "ourselves", "themselves",
        // Prepositions
        "in", "on", "at", "to", "for", "with", "by", "from", "of", "about",
        "into", "through", "during", "before", "after", "above", "below", "between",
        "under", "over", "up", "down", "out", "off", "near", "against", "along",
        "around", "among", "beyond", "within", "without", "upon", "across",
        // Conjunctions
        "and", "but", "or", "nor", "so", "yet", "if", "when", "while", "because",
        "although", "since", "unless", "until", "than", "as", "whether",
        // Common verbs
        "is", "am", "are", "was", "were", "be", "been", "being",
        "have", "has", "had", "having",
        "do", "does", "did", "doing", "done",
        "will", "would", "shall", "should", "may", "might", "can", "could", "must",
        "get", "got", "go", "went", "gone", "come", "came", "make", "made",
        "take", "took", "taken", "give", "gave", "given",
        "say", "said", "tell", "told", "see", "saw", "seen",
        "know", "knew", "known", "think", "thought",
        "find", "found", "want", "let", "put", "set", "seem",
        "keep", "kept", "leave", "left", "begin", "began",
        "show", "showed", "shown", "try", "tried",
        "ask", "asked", "need", "feel", "felt", "become", "became",
        "use", "used", "work", "worked", "call", "called",
        "look", "looked", "turn", "turned", "help", "helped",
        "start", "started", "run", "ran", "move", "moved",
        "live", "lived", "believe", "hold", "held", "bring", "brought",
        "happen", "happened", "write", "wrote", "written",
        "sit", "sat", "stand", "stood", "play", "played",
        "read", "hear", "heard", "lose", "lost", "pay", "paid",
        "meet", "met", "include", "included", "continue", "continued",
        // Common adjectives & adverbs
        "not", "very", "also", "just", "only", "even", "still", "already",
        "now", "then", "here", "there", "where", "how", "why",
        "well", "much", "many", "often", "always", "never", "ever",
        "too", "quite", "rather", "really", "almost", "enough",
        "again", "once", "far", "long", "little", "big", "small",
        "good", "great", "new", "old", "first", "last", "next",
        "right", "own", "same", "different", "large", "early", "young",
        "important", "public", "bad", "real", "best", "high", "low",
        // Common nouns
        "time", "year", "people", "way", "day", "man", "woman", "child",
        "world", "life", "hand", "part", "place", "case", "week",
        "thing", "name", "fact", "point", "end", "home", "line",
        "number", "head", "house", "side", "group", "problem", "word",
        // Other function words
        "like", "back", "one", "two", "three", "four", "five",
        "able", "may", "might", "else", "however", "though", "perhaps",
    ]
}

// MARK: - Safe array subscript

extension Array {
    nonisolated subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
