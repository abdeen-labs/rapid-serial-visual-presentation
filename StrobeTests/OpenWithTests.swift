import Foundation
import Testing
internal import UniformTypeIdentifiers
@testable import Strobe

struct OpenWithTests {

    private let documents = URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/ABC/Documents", isDirectory: true)

    // MARK: - Inbox copies

    @Test func inboxCopiesAreDeletedAfterImport() {
        let copy = documents.appending(path: "Inbox/Book.epub")
        #expect(OpenedFile.isInboxCopy(copy, documentsDirectory: documents))
        #expect(OpenedFile.item(for: copy, opensAfterImport: true, documentsDirectory: documents)
            == ImportQueue.Item(url: copy, deleteAfterImport: true, opensAfterImport: true))
    }

    @Test func inboxIsFoundWithOrWithoutPrivate() {
        let privateCopy = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application/ABC/Documents/Inbox/Book.epub")
        #expect(OpenedFile.isInboxCopy(privateCopy, documentsDirectory: documents))
        let privateDocuments = URL(fileURLWithPath: "/private/var/mobile/Containers/Data/Application/ABC/Documents", isDirectory: true)
        #expect(OpenedFile.isInboxCopy(documents.appending(path: "Inbox/Book.epub"), documentsDirectory: privateDocuments))
        #expect(OpenedFile.isInboxCopy(documents.appending(path: "Other/../Inbox/Book.epub"), documentsDirectory: documents))
    }

    @Test func originalsStay() {
        let originals = [
            URL(fileURLWithPath: "/private/var/mobile/Library/Mobile Documents/com~apple~CloudDocs/Book.epub"),
            documents.appending(path: "Book.epub"),
            documents.appending(path: "Inboxes/Book.epub"),
            documents.appending(path: "Inbox", directoryHint: .isDirectory),
        ]
        for url in originals {
            #expect(!OpenedFile.isInboxCopy(url, documentsDirectory: documents))
            #expect(!OpenedFile.item(for: url, opensAfterImport: false, documentsDirectory: documents).deleteAfterImport)
        }
        #expect(!OpenedFile.isInboxCopy(URL(string: "https://example.com/Inbox/Book.epub")!, documentsDirectory: documents))
    }

    @Test func otherImportsDontOpen() {
        #expect(!ImportQueue.Item(url: documents.appending(path: "a.pdf"), deleteAfterImport: false).opensAfterImport)
    }

    // MARK: - Router

    @MainActor @Test func openedFilesWaitForTheLibrary() {
        let router = AppRouter()
        let first = URL(fileURLWithPath: "/tmp/a.epub")
        let second = URL(fileURLWithPath: "/tmp/b.docx")
        router.openFiles([first])
        router.openFiles([second])
        #expect(router.pendingFiles == [first, second])
        #expect(router.takePendingFiles() == [first, second])
        #expect(router.pendingFiles.isEmpty)
        #expect(router.takePendingFiles().isEmpty)
        #expect(router.pendingLink == nil)
    }

    // MARK: - Declared document types

    private static var documentTypes: [[String: Any]] {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDocumentTypes") as? [[String: Any]] ?? []
    }

    @Test func opensEverythingItImports() {
        let declared = Self.documentTypes.flatMap { $0["LSItemContentTypes"] as? [String] ?? [] }.compactMap { UTType($0) }
        for type in DocumentImportPipeline.supportedContentTypes {
            #expect(declared.contains { type.conforms(to: $0) }, "\(type.identifier) isn't declared")
        }
        #expect(declared.contains(.html))
        #expect(declared.contains(UTType("public.xhtml")!))
    }

    @Test func neverClaimsToBeTheDefault() {
        #expect(!Self.documentTypes.isEmpty)
        for type in Self.documentTypes {
            #expect(type["CFBundleTypeRole"] as? String == "Viewer")
            #expect(type["LSHandlerRank"] as? String == "Alternate")
        }
        #expect(Bundle.main.object(forInfoDictionaryKey: "LSSupportsOpeningDocumentsInPlace") as? Bool == true)
    }
}
