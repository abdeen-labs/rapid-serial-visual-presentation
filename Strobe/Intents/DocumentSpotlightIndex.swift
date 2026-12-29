import AppIntents
import CoreSpotlight
import Foundation
import os

/// A document in Spotlight: found by its title or author. Siri looks here
/// for the document a request names.
@available(iOS 18.0, macOS 15.0, *)
extension DocumentEntity: IndexedEntity {
    var attributeSet: CSSearchableItemAttributeSet {
        let attributes = defaultAttributeSet
        attributes.title = title
        attributes.displayName = title
        attributes.authorNames = author.map { [$0] }
        // Spotlight's own search doesn't look at the authors, only at keywords.
        attributes.keywords = author.map { [$0] }
        return attributes
    }
}

/// Lets the system ask for documents again when it has lost them.
@available(iOS 27.0, macOS 27.0, *)
extension DocumentQuery: IndexedEntityQuery {
    @MainActor
    func reindexEntities(for identifiers: [UUID], indexDescription: CSSearchableIndexDescription) async throws {
        let documents = try IntentLibrary.documents().map { DocumentEntity(document: $0) }
        await DocumentSpotlightIndex.shared.reindex(identifiers, in: documents)
    }

    @MainActor
    func reindexAllEntities(indexDescription: CSSearchableIndexDescription) async throws {
        let documents = try IntentLibrary.documents().map { DocumentEntity(document: $0) }
        await DocumentSpotlightIndex.shared.reindexAll(documents)
    }
}

/// Keeps the library's documents in Spotlight. ``LibraryObserver`` hands it
/// the library after every save, and only what changed is sent.
///
/// What Spotlight was last given is kept in a small file in Caches, so a
/// launch sends nothing again and catches up on a change it missed, such as
/// one made just before quitting. Without the file, or after an app update,
/// everything is indexed again from nothing.
@available(iOS 18.0, macOS 15.0, *)
final class DocumentSpotlightIndex {
    static let shared = DocumentSpotlightIndex(
        spotlight: .system,
        recordURL: .cachesDirectory.appending(path: "SpotlightDocuments.plist"),
        appVersion: ReviewPrompt.currentAppVersion
    )

    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.abdeen.strobe",
        category: "Spotlight"
    )

    /// The calls to Spotlight, which tests replace.
    struct Spotlight {
        var index: ([DocumentEntity]) async throws -> Void
        var delete: ([UUID]) async throws -> Void
        var deleteAll: () async throws -> Void
    }

    /// What Spotlight has of one document. A difference sends it again.
    nonisolated struct Entry: Codable, Equatable {
        var title: String
        var author: String?
        var statusLine: String
        var symbolName: String

        /// Matches no document, so one marked with it is sent again, or
        /// removed if it has left the library.
        static let stale = Entry(title: "", author: nil, statusLine: "", symbolName: "")
    }

    nonisolated private struct Record: Codable {
        var appVersion: String
        var entries: [UUID: Entry]
    }

    private let spotlight: Spotlight
    private let recordURL: URL
    private let appVersion: String
    /// What Spotlight has, nil when that isn't known.
    private var indexed: [UUID: Entry]?
    /// The library waiting to be compared with ``indexed``.
    private var waiting: [DocumentEntity]?
    private var updateTask: Task<Void, Never>?

    init(spotlight: Spotlight, recordURL: URL, appVersion: String) {
        self.spotlight = spotlight
        self.recordURL = recordURL
        self.appVersion = appVersion
        if let data = try? Data(contentsOf: recordURL),
           let record = try? PropertyListDecoder().decode(Record.self, from: data),
           record.appVersion == appVersion {
            indexed = record.entries
        }
    }

    /// Brings Spotlight in step with the library, one update at a time. A
    /// library that changes meanwhile is compared once the update is done.
    func update(_ documents: [DocumentEntity]) {
        waiting = documents
        guard updateTask == nil else { return }
        updateTask = Task {
            while let documents = waiting {
                waiting = nil
                await send(documents)
            }
            updateTask = nil
        }
    }

    /// Sends these documents again, whether or not they changed.
    func reindex(_ identifiers: [UUID], in documents: [DocumentEntity]) async {
        for id in identifiers {
            indexed?[id] = .stale
        }
        update(documents)
        await waitUntilUpdated()
    }

    /// Clears Strobe's documents from Spotlight and sends them all again.
    func reindexAll(_ documents: [DocumentEntity]) async {
        // An update under way would record what it sent over this.
        await waitUntilUpdated()
        indexed = nil
        update(documents)
        await waitUntilUpdated()
    }

    func waitUntilUpdated() async {
        await updateTask?.value
    }

    /// Whatever fails is left out of the record, so the next save tries it
    /// again.
    private func send(_ documents: [DocumentEntity]) async {
        do {
            if indexed == nil {
                try await spotlight.deleteAll()
                indexed = [:]
            }
            let known = indexed ?? [:]
            let changed = documents.filter { known[$0.id] != Entry($0) }
            let removed = Array(Set(known.keys).subtracting(documents.map(\.id)))
            guard !changed.isEmpty || !removed.isEmpty else { return }
            if !removed.isEmpty {
                try await spotlight.delete(removed)
                for id in removed {
                    indexed?[id] = nil
                }
            }
            if !changed.isEmpty {
                try await spotlight.index(changed)
                for document in changed {
                    indexed?[document.id] = Entry(document)
                }
            }
            saveRecord()
        } catch {
            Self.logger.error("Couldn't update Spotlight: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func saveRecord() {
        guard let indexed else { return }
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try? encoder.encode(Record(appVersion: appVersion, entries: indexed)).write(to: recordURL, options: .atomic)
    }
}

@available(iOS 18.0, macOS 15.0, *)
extension DocumentSpotlightIndex.Entry {
    nonisolated init(_ document: DocumentEntity) {
        self.init(
            title: document.title,
            author: document.author,
            statusLine: document.statusLine,
            symbolName: document.symbolName
        )
    }
}

@available(iOS 18.0, macOS 15.0, *)
extension DocumentSpotlightIndex.Spotlight {
    static var system: Self {
        Self(
            index: { try await CSSearchableIndex.default().indexAppEntities($0) },
            delete: { try await CSSearchableIndex.default().deleteAppEntities(identifiedBy: $0, ofType: DocumentEntity.self) },
            deleteAll: { try await CSSearchableIndex.default().deleteAppEntities(ofType: DocumentEntity.self) }
        )
    }
}
