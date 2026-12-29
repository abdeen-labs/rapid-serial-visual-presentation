import Foundation
import Testing
import WebKit
@testable import Strobe

/// Runs `ArticleExtractor.js` on pages in a web view, as the share
/// extension and Add Article do.
@MainActor
struct ArticleExtractorTests {

    private static let paragraph = String(repeating: "The keeper climbed the stairs again that night. ", count: 14)

    private func text(ofPage body: String) async throws -> String {
        let url = try #require(Bundle.main.url(forResource: "ArticleExtractor", withExtension: "js"))
        let script = try String(contentsOf: url, encoding: .utf8)
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 402, height: 874))
        // Written from the script's own world, so there's no load to wait for.
        let result = try await webView.callAsyncJavaScript(
            "document.body.innerHTML = body;\n" + script + "\nreturn StrobeArticle.extract().text;",
            arguments: ["body": body],
            contentWorld: .defaultClient
        )
        return try #require(result as? String)
    }

    @Test func closedSectionsAreRead() async throws {
        let text = try await text(ofPage: """
            <main><h1>Lighthouse</h1><p>\(Self.paragraph)</p>
            <h2>History</h2>
            <div hidden="until-found">
            <p>Fires came first.<span style="display: none">Hidden note</span><style>.a { color: red }</style>[1]</p>
            <ul><li>Oil lamps<br>and lenses</li></ul>
            </div></main>
            """)
        #expect(text.hasSuffix("History\n\nFires came first.\n\nOil lamps and lenses"))
    }

    @Test func hiddenTextIsNotRead() async throws {
        let text = try await text(ofPage: """
            <main><h1>Lighthouse</h1><p>\(Self.paragraph)</p>
            <div hidden><p>Sign up to read more.</p></div></main>
            """)
        #expect(!text.contains("Sign up"))
    }

    @Test func wikipediaTabsAreNotRead() async throws {
        let text = try await text(ofPage: """
            <main><h1>Lighthouse</h1>
            <ul class="minerva__tab-container"><li>Article</li><li>Talk</li></ul>
            <p>\(Self.paragraph)</p></main>
            """)
        #expect(text.hasPrefix("Lighthouse\n\nThe keeper"))
    }
}
