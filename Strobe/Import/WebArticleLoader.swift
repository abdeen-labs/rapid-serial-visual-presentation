import Foundation
import SwiftData

/// Loads a link for Add Article: reads the page with the share extension's
/// ``WebPageReader``, so the article comes out as a shared one does, or
/// downloads the PDF or EPUB the link leads to for the file importer.
/// Cancelling the calling task stops either.
enum WebArticleLoader {
    static func load(_ url: URL) async throws -> WebArticleImport.Outcome {
        let reader = WebPageReader()
        do {
            let results = try await reader.read(url)
            guard var item = SharedItem(pageResults: results) else { throw WebPageReader.ReadError.noResults }
            // The page's own address, after redirects; the link itself if
            // the page reported none.
            if item.sourceURL == nil { item.sourceURL = WebPageReader.secured(url) }
            let text = item.text
            let wordCount = await Task.detached(priority: .userInitiated) {
                ApproximateWordCount.of(text)
            }.value
            return .article(item, wordCount: wordCount, statusCode: reader.statusCode)
        } catch WebPageReader.ReadError.notAWebPage(let fileURL, let mimeType) {
            let fileURL = fileURL ?? WebPageReader.secured(url)
            guard WebArticleLink.mayBeImportable(url: fileURL, mimeType: mimeType) else {
                throw WebArticleImport.Failure.unsupportedFile
            }
            return .file(try await download(fileURL, mimeType: mimeType))
        }
    }

    /// Downloads a file into a folder of its own in the temporary
    /// directory, named so the importer reads it by its extension. The
    /// import queue deletes it once imported.
    private static func download(_ url: URL, mimeType: String) async throws -> URL {
        // Like the page's web view: no cookies or cache kept.
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let (location, response) = try await session.download(from: url)
        defer { try? FileManager.default.removeItem(at: location) }

        if let statusCode = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(statusCode) {
            throw statusCode == 404 || statusCode == 410
                ? WebArticleImport.Failure.pageNotFound
                : WebArticleImport.Failure.downloadFailed(statusCode: statusCode)
        }
        guard let fileName = WebArticleLink.importableFileName(
            suggested: response.suggestedFilename,
            url: response.url ?? url,
            mimeType: response.mimeType ?? mimeType
        ) else {
            throw WebArticleImport.Failure.unsupportedFile
        }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("link_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(fileName)
        try FileManager.default.moveItem(at: location, to: file)
        return file
    }

    /// Adds a loaded article to the library as the share extension's items
    /// are added (``ShareInboxImporter``): cleaned at the cleaning level,
    /// keeping the page's address as its file name.
    static func add(_ item: SharedItem, to context: ModelContext, wordsPerMinute: Int) async throws {
        var item = item
        item.dateShared = Date()
        let cleaningLevel = TextCleaningLevel.resolve(
            UserDefaults.standard.string(forKey: TextCleaningLevel.storageKey) ?? ""
        )
        let shared = item
        let prepared = await Task.detached(priority: .userInitiated) {
            TextImport.prepare(ShareInboxImporter.readableText(of: shared, cleaningLevel: cleaningLevel))
        }.value
        guard let prepared else { throw WebArticleImport.Failure.noText }
        try Task.checkCancellation()

        let document = ShareInboxImporter.makeDocument(for: item, from: prepared, wordsPerMinute: wordsPerMinute)
        context.insert(document)
        do {
            try context.save()
        } catch {
            context.delete(document)
            throw WebArticleImport.Failure.couldNotSave(error.localizedDescription)
        }
    }
}
