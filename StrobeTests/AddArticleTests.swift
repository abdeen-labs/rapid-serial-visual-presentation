import Foundation
import Testing
@testable import Strobe

struct AddArticleTests {

    private func link(_ text: String) -> String? {
        WebArticleLink.url(from: text)?.absoluteString
    }

    // MARK: - Reading a link

    @Test func aBareAddressGetsHTTPS() {
        #expect(link("example.com/story") == "https://example.com/story")
        #expect(link("www.example.com") == "https://www.example.com")
    }

    @Test func surroundingWhitespaceIsIgnored() {
        #expect(link("  \thttps://example.com/story \n") == "https://example.com/story")
    }

    @Test func aFullAddressKeepsItsScheme() {
        #expect(link("https://example.com/a?b=c#d") == "https://example.com/a?b=c#d")
        #expect(link("HTTP://example.com/a") == "http://example.com/a")
    }

    @Test func aLinkIsFoundInASentence() {
        #expect(link("Read this: https://example.com/a-story. It's good.") == "https://example.com/a-story")
        #expect(link("Worth a look\nexample.com/story") == "https://example.com/story")
    }

    @Test func wrappingAndTrailingPunctuationComeOff() {
        #expect(link("<https://example.com/x>") == "https://example.com/x")
        #expect(link("\u{201C}example.com/x\u{201D}") == "https://example.com/x")
        #expect(link("example.com/x.") == "https://example.com/x")
        #expect(link("(example.com/x)") == "https://example.com/x")
    }

    @Test func balancedParenthesesStay() {
        #expect(link("https://en.wikipedia.org/wiki/Mercury_(planet)") == "https://en.wikipedia.org/wiki/Mercury_(planet)")
    }

    @Test func internationalDomainsBecomeASCII() {
        #expect(WebArticleLink.url(from: "مثال.إختبار/مقالة")?.host() == "xn--mgbh0fb.xn--kgbechtv")
        #expect(WebArticleLink.url(from: "https://пример.испытание")?.host() == "xn--e1afmkfd.xn--80akhbyknj4f")
        #expect(WebArticleLink.url(from: "Bücher.DE")?.host() == "xn--bcher-kva.de")
    }

    @Test func punycodeMatchesRFC3492() {
        #expect(WebArticleLink.punycode("bücher") == "bcher-kva")
        #expect(WebArticleLink.punycode("münchen") == "mnchen-3ya")
        #expect(WebArticleLink.punycode("مثال") == "mgbh0fb")
        #expect(WebArticleLink.punycode("例え") == "r8jz45g")
    }

    @Test func otherCharactersArePercentEncoded() {
        #expect(link("https://example.com/caf\u{E9}") == "https://example.com/caf%C3%A9")
        #expect(link("https://example.com/a%20b") == "https://example.com/a%20b")
    }

    @Test func portsAndIPAddressesWork() {
        #expect(link("example.com:8080/x") == "https://example.com:8080/x")
        #expect(link("192.168.1.10/page") == "https://192.168.1.10/page")
    }

    @Test func textWithoutALinkHasNone() {
        #expect(link("") == nil)
        #expect(link("hello") == nil)
        #expect(link("localhost:3000") == nil)
        #expect(link("write to me@example.com") == nil)
        #expect(link("ftp://example.com/file") == nil)
        #expect(link("javascript:alert(1)") == nil)
    }

    // MARK: - The same page twice

    @Test func addressesForTheSamePageMatch() throws {
        let stored = try #require(URL(string: "https://www.Example.com/story/"))
        let typed = try #require(URL(string: "http://example.com/story#comments"))
        #expect(WebArticleLink.matchKey(for: stored) == WebArticleLink.matchKey(for: typed))
    }

    @Test func differentQueriesAreDifferentPages() throws {
        let first = try #require(URL(string: "https://example.com/item?id=1"))
        let second = try #require(URL(string: "https://example.com/item?id=2"))
        #expect(WebArticleLink.matchKey(for: first) != WebArticleLink.matchKey(for: second))
    }

    // MARK: - What a response means

    @Test func missingPagesFail() {
        #expect(WebPageReader.problem(statusCode: 404, mimeType: "text/html", url: nil) == .notFound)
        #expect(WebPageReader.problem(statusCode: 410, mimeType: "text/html", url: nil) == .notFound)
    }

    @Test func otherErrorPagesStillLoad() {
        // A challenge or sign-in page can still lead to the text.
        #expect(WebPageReader.problem(statusCode: 403, mimeType: "text/html", url: nil) == nil)
        #expect(WebPageReader.problem(statusCode: 503, mimeType: "text/html", url: nil) == nil)
    }

    @Test func pagesAndPlainTextAreRead() {
        #expect(WebPageReader.problem(statusCode: 200, mimeType: "text/html", url: nil) == nil)
        #expect(WebPageReader.problem(statusCode: 200, mimeType: "application/xhtml+xml", url: nil) == nil)
        #expect(WebPageReader.problem(statusCode: 200, mimeType: "text/plain", url: nil) == nil)
        #expect(WebPageReader.problem(statusCode: nil, mimeType: nil, url: nil) == nil)
    }

    @Test func filesAreNotPages() throws {
        let url = try #require(URL(string: "https://example.com/book.pdf"))
        #expect(WebPageReader.problem(statusCode: 200, mimeType: "application/pdf", url: url)
            == .notAWebPage(url: url, mimeType: "application/pdf"))
    }

    @Test func plainHTTPIsUpgraded() throws {
        let url = try #require(URL(string: "http://example.com:80/a?b=c"))
        #expect(WebPageReader.secured(url).absoluteString == "https://example.com/a?b=c")
        let secure = try #require(URL(string: "https://example.com/a"))
        #expect(WebPageReader.secured(secure) == secure)
    }

    // MARK: - Files a link leads to

    @Test func aFileIsNamedForItsType() throws {
        let url = try #require(URL(string: "https://example.com/download?id=3"))
        #expect(WebArticleLink.importableFileName(suggested: nil, url: url, mimeType: "application/pdf") == "download.pdf")
        #expect(WebArticleLink.importableFileName(suggested: "Book.epub", url: url, mimeType: "application/epub+zip") == "Book.epub")
    }

    @Test func filesStrobeCantReadAreTurnedAway() throws {
        let url = try #require(URL(string: "https://example.com/photo.jpg"))
        #expect(WebArticleLink.importableFileName(suggested: nil, url: url, mimeType: "image/jpeg") == nil)
        #expect(!WebArticleLink.mayBeImportable(url: url, mimeType: "image/jpeg"))
    }

    @Test func aGenericFileIsWorthDownloading() throws {
        let url = try #require(URL(string: "https://example.com/get"))
        #expect(WebArticleLink.mayBeImportable(url: url, mimeType: "application/octet-stream"))
    }

    // MARK: - The sheet

    private let article = SharedItem(
        source: .webPage,
        title: "A Story",
        text: "Some words to read.",
        sourceURL: URL(string: "https://example.com/story")
    )

    private func loadingForm() -> WebArticleImport {
        var form = WebArticleImport()
        form.text = "example.com/story"
        _ = form.submit()
        return form
    }

    @Test func textWithoutALinkCantBeAdded() {
        var form = WebArticleImport()
        form.text = "not a link"
        #expect(!form.canSubmit)
        #expect(form.submit() == nil)
        #expect(form.phase == .failed(.noLink))
        #expect(form.status == "No link found.")
    }

    @Test func editingClearsAFailure() {
        var form = WebArticleImport()
        form.text = "not a link"
        _ = form.submit()
        form.text = "example.com/story"
        #expect(form.phase == .editing)
        #expect(form.status == nil)
        #expect(form.canSubmit)
    }

    @Test func addLoadsTheLink() throws {
        var form = WebArticleImport()
        form.text = "example.com/story"
        let url = try #require(URL(string: "https://example.com/story"))
        #expect(form.submit() == .load(url))
        #expect(form.phase == .loading(url))
        #expect(form.isBusy)
        #expect(!form.canSubmit)
        #expect(form.submit() == nil)
    }

    @Test func anArticleIsAdded() {
        var form = loadingForm()
        #expect(form.finishLoading(.article(article, wordCount: 800, statusCode: 200)) == article)
        #expect(form.phase == .adding)
        form.finishAdding()
        #expect(form.phase == .done)
    }

    @Test func aShortPageWaitsForAddAnyway() {
        var form = loadingForm()
        #expect(form.finishLoading(.article(article, wordCount: 12, statusCode: 200)) == nil)
        #expect(form.phase == .short(article, wordCount: 12, statusCode: 200))
        #expect(form.status == "Only 12 words on the page.")
        #expect(form.confirmationTitle == "Add Anyway")
        #expect(form.canSubmit)
        #expect(form.submit() == .add(article))
        #expect(form.phase == .adding)
    }

    @Test func aShortErrorPageSaysSo() {
        var form = loadingForm()
        _ = form.finishLoading(.article(article, wordCount: 30, statusCode: 403))
        #expect(form.status == "The site answered with error 403.")
    }

    @Test func aFileFinishesTheSheet() throws {
        var form = loadingForm()
        let file = URL(fileURLWithPath: "/tmp/book.pdf")
        #expect(form.finishLoading(.file(file)) == nil)
        #expect(form.phase == .done)
    }

    @Test func cancellingGoesBackToEditing() {
        var form = loadingForm()
        form.fail(CancellationError())
        #expect(form.phase == .editing)
        #expect(form.canSubmit)
    }

    @Test func failuresAreReported() {
        var form = loadingForm()
        form.fail(URLError(.notConnectedToInternet))
        #expect(form.phase == .failed(.offline))
        #expect(form.status == "No internet connection.")
    }

    @Test func errorsMapToFailures() {
        #expect(WebArticleImport.failure(for: URLError(.cannotFindHost)) == .siteNotFound)
        #expect(WebArticleImport.failure(for: URLError(.timedOut)) == .timedOut)
        #expect(WebArticleImport.failure(for: URLError(.appTransportSecurityRequiresSecureConnection)) == .insecure)
        #expect(WebArticleImport.failure(for: URLError(.cancelled)) == nil)
        #expect(WebArticleImport.failure(for: WebPageReader.ReadError.notFound) == .pageNotFound)
        #expect(WebArticleImport.failure(for: WebPageReader.ReadError.noResults) == .noText)
        #expect(WebArticleImport.failure(for: WebPageReader.ReadError.notAWebPage(url: nil, mimeType: "image/png")) == .unsupportedFile)
    }
}
