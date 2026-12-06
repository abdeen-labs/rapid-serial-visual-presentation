import Foundation
import WebKit

/// Reads a page in an offscreen web view and runs `ArticleExtractor.js` on
/// it, for links shared from apps other than Safari and for links added in
/// the app (`WebArticleLoader`). The app and the share extension both
/// compile this file and bundle the script, so it uses nothing app-only.
///
/// The page loads first without its own scripts: that's faster, and it
/// skips the overlays and paywall scripts that hide article text. A page
/// that builds its text with script comes back nearly empty that way, so
/// it loads again with scripts on. Either way it loads without cookies,
/// images, media, or web fonts, and keeps no website data. Nothing shows:
/// the web view is never on screen and has no UI delegate, so a page can't
/// open windows or alerts.
@MainActor
final class WebPageReader: NSObject {
    nonisolated enum ReadError: Error, Equatable {
        case missingScript
        case noResults
        /// The server says the page doesn't exist (404 or 410).
        case notFound
        /// The link leads to something other than a web page, such as a
        /// PDF. `url` is where it led, after any redirects.
        case notAWebPage(url: URL?, mimeType: String)
    }

    /// Past this, the page is read as far as it has loaded, or the load
    /// fails if nothing has arrived.
    private static let loadTimeout: Duration = .seconds(15)
    /// A script-free load with fewer words than this is tried again with scripts.
    private static let scriptFreeMinimumWords = 60
    /// What a web view reads as a page. Anything else is a file.
    nonisolated private static let pageMIMETypes: Set<String> = ["text/html", "application/xhtml+xml", "text/plain"]

    private static let extractorScript: String? = Bundle.main
        .url(forResource: "ArticleExtractor", withExtension: "js")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

    private var loadContinuation: CheckedContinuation<Void, Error>?
    /// Whether the page loading now has started to arrive.
    private var hasCommitted = false
    /// The HTTP status of the last page that answered, if any.
    private(set) var statusCode: Int?

    /// The dictionary `ArticleExtractor.js` returns for the page at `url`.
    /// Cancelling the calling task stops the load.
    func read(_ url: URL) async throws -> [String: Any] {
        guard let script = Self.extractorScript else { throw ReadError.missingScript }
        let url = Self.secured(url)

        let scriptFree: [String: Any]?
        do {
            scriptFree = try await read(url, script: script, allowingPageScripts: false)
        } catch let error where Self.isFinal(error) {
            // The page can't be reached or isn't a page, and its scripts
            // won't change that.
            throw error
        } catch {
            scriptFree = nil
        }
        if let scriptFree, Self.wordCount(of: scriptFree) >= Self.scriptFreeMinimumWords {
            return scriptFree
        }
        let scripted: [String: Any]?
        do {
            scripted = try await read(url, script: script, allowingPageScripts: true)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            scripted = nil
        }
        let best = [scriptFree, scripted]
            .compactMap { $0 }
            .max { Self.wordCount(of: $0) < Self.wordCount(of: $1) }
        guard let best else { throw ReadError.noResults }
        return best
    }

    private func read(_ url: URL, script: String, allowingPageScripts: Bool) async throws -> [String: Any] {
        try Task.checkCancellation()
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = allowingPageScripts
        if let rules = await Self.blockingRules() {
            configuration.userContentController.add(rules)
        }
        // A tablet-sized viewport: wide enough for the article layout,
        // narrow enough to leave out most sidebars.
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 834, height: 1194), configuration: configuration)
        webView.navigationDelegate = self
        defer {
            webView.stopLoading()
            webView.navigationDelegate = nil
        }

        hasCommitted = false
        let timeout = Task { [weak self] in
            try await Task.sleep(for: Self.loadTimeout)
            self?.loadTimedOut()
        }
        defer { timeout.cancel() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                loadContinuation = continuation
                webView.load(URLRequest(url: url))
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.finishLoading(.failure(CancellationError()))
            }
        }
        try Task.checkCancellation()

        // Runs apart from the page's own scripts, which can't interfere.
        let result = try await webView.callAsyncJavaScript(
            script + "\nreturn StrobeArticle.extract();",
            contentWorld: .defaultClient
        )
        guard let results = result as? [String: Any] else { throw ReadError.noResults }
        return results
    }

    private func finishLoading(_ result: Result<Void, Error>) {
        loadContinuation?.resume(with: result)
        loadContinuation = nil
    }

    /// A page that has started to arrive is read as far as it got; one that
    /// never did has failed.
    private func loadTimedOut() {
        finishLoading(hasCommitted ? .success(()) : .failure(URLError(.timedOut)))
    }

    private static func wordCount(of results: [String: Any]) -> Int {
        ApproximateWordCount.of(results[SharedItem.PageKey.text] as? String ?? "")
    }

    /// Errors that loading the page again with its scripts can't fix.
    nonisolated private static func isFinal(_ error: Error) -> Bool {
        switch error {
        case is CancellationError, is URLError: true
        case let error as ReadError: error != .noResults && error != .missingScript
        default: false
        }
    }

    /// `url` over HTTPS. App Transport Security refuses plain HTTP, and
    /// nearly every site serves both.
    nonisolated static func secured(_ url: URL) -> URL {
        guard url.scheme?.lowercased() == "http",
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.scheme = "https"
        if components.port == 80 { components.port = nil }
        return components.url ?? url
    }

    /// What's wrong with a page's response, or nil when it can be read: a
    /// missing page, or a file rather than a page. Other error statuses load
    /// as usual, since a challenge or sign-in page can still lead to the text.
    nonisolated static func problem(statusCode: Int?, mimeType: String?, url: URL?) -> ReadError? {
        if statusCode == 404 || statusCode == 410 { return .notFound }
        guard let mimeType = mimeType?.lowercased(), !mimeType.isEmpty,
              !pageMIMETypes.contains(mimeType) else { return nil }
        return .notAWebPage(url: url, mimeType: mimeType)
    }

    /// Blocks what the text doesn't need, so pages load faster and lighter.
    private static func blockingRules() async -> WKContentRuleList? {
        let rules = #"[{"trigger":{"url-filter":".*","resource-type":["image","media","font"]},"action":{"type":"block"}}]"#
        return try? await WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: "StrobeShareBlockedResources",
            encodedContentRuleList: rules
        )
    }
}

extension WebPageReader: WKNavigationDelegate {
    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse
    ) async -> WKNavigationResponsePolicy {
        guard navigationResponse.isForMainFrame else { return .allow }
        let response = navigationResponse.response
        let statusCode = (response as? HTTPURLResponse)?.statusCode
        self.statusCode = statusCode
        if let problem = Self.problem(statusCode: statusCode, mimeType: response.mimeType, url: response.url) {
            finishLoading(.failure(problem))
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        hasCommitted = true
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finishLoading(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail(with: error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail(with: error)
    }

    private func fail(with error: Error) {
        // A redirect cancels the navigation it replaces; the page is still loading.
        if (error as? URLError)?.code == .cancelled { return }
        finishLoading(.failure(error))
    }
}
