import Foundation

extension Document {
    var progressPercentage: Int {
        Int(progress * 100)
    }

    var kind: DocumentKind {
        DocumentKind(fileName: fileName)
    }

    var readingStatus: ReadingStatus {
        ReadingStatus(progress: progress)
    }

    /// Words after the resume position.
    var remainingWordCount: Int {
        max(0, wordCount - 1 - currentWordIndex)
    }

    /// Minutes to finish from the resume position at the document's speed,
    /// which counts the timing settings' pauses (see ``ReadingPace``).
    var remainingMinutes: Int {
        ReadingTime.minutes(words: remainingWordCount, wordsPerMinute: wordsPerMinute)
    }

    /// Whether library search finds the document for `query`: in its title
    /// or its author.
    func matchesSearch(_ query: String) -> Bool {
        Self.matches(query, title: title, author: author)
    }

    nonisolated static func matches(_ query: String, title: String, author: String?) -> Bool {
        title.localizedCaseInsensitiveContains(query)
            || (author?.localizedCaseInsensitiveContains(query) ?? false)
    }

    /// What VoiceOver calls the document where its cover stands for it:
    /// the title, then who wrote it, since a book's own cover shows them
    /// only in its picture.
    var spokenTitle: String {
        Self.spokenTitle(title: title, author: author)
    }

    nonisolated static func spokenTitle(title: String, author: String?) -> String {
        guard let author else { return title }
        return "\(title), by \(author)"
    }
}
