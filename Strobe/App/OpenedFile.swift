import Foundation

/// A file opened with Strobe from Finder, the Files app, or another app's
/// share sheet, which the library imports as it does a dropped file.
nonisolated enum OpenedFile {

    /// The import queue's item for an opened file. When the other app can't
    /// share the file itself, iOS hands Strobe a copy in its
    /// `Documents/Inbox` folder, which is Strobe's to delete once imported.
    /// Anything else is the original, opened in place, and stays.
    static func item(
        for url: URL, opensAfterImport: Bool, documentsDirectory: URL = URL.documentsDirectory
    ) -> ImportQueue.Item {
        ImportQueue.Item(
            url: url,
            deleteAfterImport: isInboxCopy(url, documentsDirectory: documentsDirectory),
            opensAfterImport: opensAfterImport
        )
    }

    /// Whether `url` is inside the `Inbox` folder of `documentsDirectory`.
    static func isInboxCopy(_ url: URL, documentsDirectory: URL) -> Bool {
        guard url.isFileURL else { return false }
        let inbox = path(of: documentsDirectory.appending(path: "Inbox", directoryHint: .isDirectory))
        return path(of: url).hasPrefix(inbox + "/")
    }

    /// The file's path, standardized, without a trailing slash, and without
    /// the `/private` that the same folder's path may or may not start with.
    private static func path(of url: URL) -> String {
        var path = url.standardizedFileURL.path(percentEncoded: false)
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }
        if path.hasPrefix("/private/") { path.removeFirst("/private".count) }
        return path
    }
}
