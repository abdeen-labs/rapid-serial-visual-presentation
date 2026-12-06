import Foundation

/// Add Article's state (``AddArticleView``): the link being typed, then the
/// page loading, then the article being added, or what went wrong.
///
/// Pure, so the sheet's decisions can be tested: which link the text
/// holds, when Add is offered, and what each outcome of a load means.
nonisolated struct WebArticleImport: Equatable {
    nonisolated enum Phase: Equatable {
        case editing
        case loading(URL)
        /// A page with only a few words, such as a sign-in or subscription
        /// wall, held for Add Anyway.
        case short(SharedItem, wordCount: Int, statusCode: Int?)
        case failed(Failure)
        /// The article is being turned into a document.
        case adding
        /// The article is in the library, or its file is on the import queue.
        case done
    }

    /// What a load can come to.
    nonisolated enum Outcome: Equatable {
        case article(SharedItem, wordCount: Int, statusCode: Int?)
        /// The link led to a file, downloaded here for the importer.
        case file(URL)
    }

    nonisolated enum Failure: Error, Equatable {
        case noLink
        case offline
        case siteNotFound
        case cannotConnect
        case insecure
        case timedOut
        case tooManyRedirects
        case pageNotFound
        case unsupportedFile
        case noText
        case downloadFailed(statusCode: Int)
        case couldNotLoad
        case couldNotSave(String)

        var message: String {
            switch self {
            case .noLink: "No link found."
            case .offline: "No internet connection."
            case .siteNotFound: "Couldn't find that site."
            case .cannotConnect: "Couldn't connect to the site."
            case .insecure: "Couldn't connect to the site securely."
            case .timedOut: "The page took too long to load."
            case .tooManyRedirects: "The page redirects too many times."
            case .pageNotFound: "That page doesn't exist."
            case .unsupportedFile: "The link leads to a file Strobe can't read."
            case .noText: "No text found on the page."
            case .downloadFailed(let statusCode): "Couldn't download the file (error \(statusCode))."
            case .couldNotLoad: "Couldn't load the page."
            case .couldNotSave(let reason): "Could not save: \(reason)"
            }
        }
    }

    /// Fewer words than this is likely a wall rather than the article.
    static let minimumWords = 50

    /// The text field: an address, or text with one in it.
    var text = "" {
        didSet {
            // Editing after a failure starts over.
            guard text != oldValue else { return }
            switch phase {
            case .failed, .short: phase = .editing
            default: break
            }
        }
    }
    private(set) var phase = Phase.editing

    /// The link to load, from ``text``.
    var link: URL? { WebArticleLink.url(from: text) }

    /// Whether a load or add is under way, or the sheet is about to close.
    var isBusy: Bool {
        switch phase {
        case .loading, .adding, .done: true
        case .editing, .failed, .short: false
        }
    }

    /// Whether Add does something: adds a short page as it is, or loads the
    /// link.
    var canSubmit: Bool {
        switch phase {
        case .short: true
        case .editing, .failed: link != nil
        case .loading, .adding, .done: false
        }
    }

    var confirmationTitle: String {
        if case .short = phase { "Add Anyway" } else { "Add" }
    }

    /// The status or error to show under the link, if any.
    var status: String? {
        switch phase {
        case .failed(let failure):
            return failure.message
        case .short(_, let wordCount, let statusCode):
            if let statusCode, statusCode >= 400 {
                return "The site answered with error \(statusCode)."
            }
            return wordCount == 1 ? "Only 1 word on the page." : "Only \(wordCount) words on the page."
        case .editing, .loading, .adding, .done:
            return nil
        }
    }

    /// What Add should do now.
    nonisolated enum Action: Equatable {
        case load(URL)
        case add(SharedItem)
    }

    /// Add: loads the link, or adds the short page held for Add Anyway.
    /// Nil when there's nothing to do.
    mutating func submit() -> Action? {
        switch phase {
        case .short(let item, _, _):
            phase = .adding
            return .add(item)
        case .editing, .failed:
            guard let link else {
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    phase = .failed(.noLink)
                }
                return nil
            }
            phase = .loading(link)
            return .load(link)
        case .loading, .adding, .done:
            return nil
        }
    }

    /// Takes in a load's outcome. Returns the article to add when it has
    /// enough words; a file goes to the importer, and the sheet is done.
    mutating func finishLoading(_ outcome: Outcome) -> SharedItem? {
        guard case .loading = phase else { return nil }
        switch outcome {
        case .article(let item, let wordCount, let statusCode):
            if wordCount >= Self.minimumWords {
                phase = .adding
                return item
            }
            phase = .short(item, wordCount: wordCount, statusCode: statusCode)
            return nil
        case .file:
            phase = .done
            return nil
        }
    }

    /// Takes in a failed load or add. A cancellation goes back to editing.
    mutating func fail(_ error: Error) {
        switch phase {
        case .loading, .adding:
            phase = Self.failure(for: error).map(Phase.failed) ?? .editing
        case .editing, .short, .failed, .done:
            break
        }
    }

    mutating func finishAdding() {
        guard case .adding = phase else { return }
        phase = .done
    }

    /// What `error` means to someone adding a link, or nil for a
    /// cancellation.
    static func failure(for error: Error) -> Failure? {
        switch error {
        case let failure as Failure:
            return failure
        case is CancellationError:
            return nil
        case let error as WebPageReader.ReadError:
            switch error {
            case .notFound: return .pageNotFound
            case .notAWebPage: return .unsupportedFile
            case .noResults, .missingScript: return .noText
            }
        case let error as URLError:
            switch error.code {
            case .cancelled:
                return nil
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed, .internationalRoamingOff:
                return .offline
            case .cannotFindHost, .dnsLookupFailed:
                return .siteNotFound
            case .cannotConnectToHost:
                return .cannotConnect
            case .appTransportSecurityRequiresSecureConnection, .secureConnectionFailed,
                 .serverCertificateHasBadDate, .serverCertificateUntrusted,
                 .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid,
                 .clientCertificateRejected, .clientCertificateRequired:
                return .insecure
            case .timedOut:
                return .timedOut
            case .httpTooManyRedirects, .redirectToNonExistentLocation:
                return .tooManyRedirects
            case .badURL, .unsupportedURL:
                return .noLink
            default:
                return .couldNotLoad
            }
        default:
            return .couldNotLoad
        }
    }
}
