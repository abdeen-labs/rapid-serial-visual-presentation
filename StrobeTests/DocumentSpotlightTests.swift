import CoreSpotlight
import Foundation
import Testing
@testable import Strobe

/// What Spotlight is sent as the library changes.
@MainActor
struct DocumentSpotlightTests {

    /// Stands in for Spotlight: what it holds, and every call made to it.
    private final class FakeSpotlight {
        enum Call: Equatable {
            case index(Set<UUID>)
            case delete(Set<UUID>)
            case deleteAll
        }

        struct Refusal: Error {}

        var calls: [Call] = []
        var refuses = false
        /// Runs once while the next documents are being indexed.
        var duringNextIndex: (() -> Void)?

        @available(iOS 18.0, macOS 15.0, *)
        var spotlight: DocumentSpotlightIndex.Spotlight {
            .init(
                index: { documents in
                    if self.refuses { throw Refusal() }
                    self.calls.append(.index(Set(documents.map(\.id))))
                    let action = self.duringNextIndex
                    self.duringNextIndex = nil
                    action?()
                    await Task.yield()
                },
                delete: { ids in
                    if self.refuses { throw Refusal() }
                    self.calls.append(.delete(Set(ids)))
                },
                deleteAll: {
                    if self.refuses { throw Refusal() }
                    self.calls.append(.deleteAll)
                }
            )
        }
    }

    private let fake = FakeSpotlight()
    private let recordURL = URL.temporaryDirectory.appending(path: "DocumentSpotlightTests-\(UUID().uuidString).plist")

    @available(iOS 18.0, macOS 15.0, *)
    private func makeIndex(appVersion: String = "1.0") -> DocumentSpotlightIndex {
        DocumentSpotlightIndex(spotlight: fake.spotlight, recordURL: recordURL, appVersion: appVersion)
    }

    private func makeDocument(_ title: String, author: String? = nil) -> Document {
        let document = Document(
            title: title,
            fileName: "\(title).epub",
            bookmarkData: Data(),
            words: Array(repeating: "word", count: 101)
        )
        document.author = author
        return document
    }

    private func entities(_ documents: Document...) -> [DocumentEntity] {
        documents.map { DocumentEntity(document: $0) }
    }

    @available(iOS 18.0, macOS 15.0, *)
    @Test func aDocumentIsFoundByItsTitleAndAuthor() {
        let attributes = DocumentEntity(document: makeDocument("Emma", author: "Jane Austen")).attributeSet
        #expect(attributes.title == "Emma")
        #expect(attributes.displayName == "Emma")
        #expect(attributes.authorNames == ["Jane Austen"])
        #expect(attributes.keywords == ["Jane Austen"])
        let unsigned = DocumentEntity(document: makeDocument("Notes")).attributeSet
        #expect(unsigned.authorNames == nil)
        #expect(unsigned.keywords == nil)
    }

    @available(iOS 18.0, macOS 15.0, *)
    @Test func theFirstUpdateStartsFromNothing() async {
        defer { try? FileManager.default.removeItem(at: recordURL) }
        let emma = makeDocument("Emma"), notes = makeDocument("Notes")
        let index = makeIndex()

        index.update(entities(emma, notes))
        await index.waitUntilUpdated()
        #expect(fake.calls == [.deleteAll, .index([emma.id, notes.id])])
    }

    @available(iOS 18.0, macOS 15.0, *)
    @Test func onlyWhatChangedIsSent() async {
        defer { try? FileManager.default.removeItem(at: recordURL) }
        let emma = makeDocument("Emma"), notes = makeDocument("Notes")
        let index = makeIndex()
        index.update(entities(emma, notes))
        await index.waitUntilUpdated()
        fake.calls = []

        index.update(entities(emma, notes))
        await index.waitUntilUpdated()
        #expect(fake.calls.isEmpty)

        emma.title = "Emma, Volume One"
        index.update(entities(emma, notes))
        await index.waitUntilUpdated()
        #expect(fake.calls == [.index([emma.id])])

        notes.currentWordIndex = 50
        index.update(entities(emma, notes))
        await index.waitUntilUpdated()
        #expect(fake.calls.last == .index([notes.id]))
    }

    @available(iOS 18.0, macOS 15.0, *)
    @Test func aDeletedDocumentLeavesSpotlight() async {
        defer { try? FileManager.default.removeItem(at: recordURL) }
        let emma = makeDocument("Emma"), notes = makeDocument("Notes")
        let index = makeIndex()
        index.update(entities(emma, notes))
        await index.waitUntilUpdated()
        fake.calls = []

        index.update(entities(emma))
        await index.waitUntilUpdated()
        #expect(fake.calls == [.delete([notes.id])])
    }

    @available(iOS 18.0, macOS 15.0, *)
    @Test func theNextLaunchSendsOnlyWhatItMissed() async {
        defer { try? FileManager.default.removeItem(at: recordURL) }
        let emma = makeDocument("Emma"), notes = makeDocument("Notes"), added = makeDocument("Added")
        let firstLaunch = makeIndex()
        firstLaunch.update(entities(emma, notes))
        await firstLaunch.waitUntilUpdated()
        fake.calls = []

        let nextLaunch = makeIndex()
        nextLaunch.update(entities(emma, added))
        await nextLaunch.waitUntilUpdated()
        #expect(fake.calls == [.delete([notes.id]), .index([added.id])])
    }

    @available(iOS 18.0, macOS 15.0, *)
    @Test func anAppUpdateIndexesEverythingAgain() async {
        defer { try? FileManager.default.removeItem(at: recordURL) }
        let emma = makeDocument("Emma")
        let before = makeIndex(appVersion: "1.0")
        before.update(entities(emma))
        await before.waitUntilUpdated()
        fake.calls = []

        let after = makeIndex(appVersion: "1.1")
        after.update(entities(emma))
        await after.waitUntilUpdated()
        #expect(fake.calls == [.deleteAll, .index([emma.id])])
    }

    @available(iOS 18.0, macOS 15.0, *)
    @Test func aRefusedChangeIsTriedAtTheNextSave() async {
        defer { try? FileManager.default.removeItem(at: recordURL) }
        let emma = makeDocument("Emma")
        let index = makeIndex()
        fake.refuses = true
        index.update(entities(emma))
        await index.waitUntilUpdated()
        #expect(fake.calls.isEmpty)

        fake.refuses = false
        index.update(entities(emma))
        await index.waitUntilUpdated()
        #expect(fake.calls == [.deleteAll, .index([emma.id])])
    }

    @available(iOS 18.0, macOS 15.0, *)
    @Test func aChangeMadeDuringAnUpdateFollowsIt() async {
        defer { try? FileManager.default.removeItem(at: recordURL) }
        let emma = makeDocument("Emma"), notes = makeDocument("Notes")
        let index = makeIndex()
        fake.duringNextIndex = { index.update(self.entities(notes)) }

        index.update(entities(emma))
        await index.waitUntilUpdated()
        #expect(fake.calls == [.deleteAll, .index([emma.id]), .delete([emma.id]), .index([notes.id])])
    }

    @available(iOS 18.0, macOS 15.0, *)
    @Test func reindexingSendsUnchangedDocumentsAndRemovesMissingOnes() async {
        defer { try? FileManager.default.removeItem(at: recordURL) }
        let emma = makeDocument("Emma"), notes = makeDocument("Notes"), gone = UUID()
        let index = makeIndex()
        index.update(entities(emma, notes))
        await index.waitUntilUpdated()
        fake.calls = []

        await index.reindex([emma.id, gone], in: entities(emma, notes))
        #expect(fake.calls == [.delete([gone]), .index([emma.id])])

        fake.calls = []
        await index.reindexAll(entities(emma, notes))
        #expect(fake.calls == [.deleteAll, .index([emma.id, notes.id])])
    }
}
