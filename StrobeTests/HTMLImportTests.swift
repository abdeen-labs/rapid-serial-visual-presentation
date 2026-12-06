import Foundation
import Testing
internal import UniformTypeIdentifiers
@testable import Strobe

struct HTMLImportTests {

    private static func blocks(_ html: String) -> [TextBlock] {
        HTMLTextExtractor.blocks(of: EPUBContent.parse(Data(html.utf8), options: HTMLTextExtractor.webPage))
    }

    // MARK: - Detection

    @Test func detectsWebPages() {
        for name in ["page.html", "Page.HTM", "page.xhtml", "page.xht"] {
            #expect(DocumentImportPipeline.resolveSourceType(for: URL(fileURLWithPath: "/tmp/\(name)")) == .html)
        }
        #expect(DocumentImportPipeline.resolveSourceType(for: URL(fileURLWithPath: "/tmp/page.webarchive")) == .webArchive)
        #expect(DocumentImportPipeline.resolveSourceType(for: URL(fileURLWithPath: "/tmp/page"), detectedContentType: .html) == .html)
        #expect(DocumentImportPipeline.resolveSourceType(
            for: URL(fileURLWithPath: "/tmp/page"), detectedContentType: UTType("public.xhtml")
        ) == .html)
        #expect(DocumentImportPipeline.resolveSourceType(
            for: URL(fileURLWithPath: "/tmp/page"), detectedContentType: .webArchive
        ) == .webArchive)
        #expect(DocumentImportPipeline.supportedContentTypes.contains(.html))
        #expect(DocumentImportPipeline.supportedContentTypes.contains(.webArchive))
        #expect(DocumentImportPipeline.resolveTitle(metadataTitle: nil, fileName: "field_notes.html") == "Field Notes")
        #expect(DocumentImportPipeline.resolveTitle(metadataTitle: nil, fileName: "field_notes.webarchive") == "Field Notes")
    }

    @Test func webPagesAreLabeled() {
        #expect(DocumentKind(fileName: "Page.html") == .html)
        #expect(DocumentKind(fileName: "Page.htm") == .html)
        #expect(DocumentKind(fileName: "Page.xhtml") == .html)
        #expect(DocumentKind.html.label == "HTML")
        #expect(DocumentKind(fileName: "Page.webarchive") == .web)
    }

    // MARK: - Title

    @Test func titleComesFromThePage() {
        #expect(HTMLTextExtractor.title(in: "<head><title>\n Field &amp; Notes </title></head>") == "Field & Notes")
        #expect(HTMLTextExtractor.title(in: "<head><title></title></head>") == nil)
        #expect(HTMLTextExtractor.title(in: "<body><svg><title>Logo</title></svg></body>") == nil)
        #expect(HTMLTextExtractor.title(pageTitle: "The Plan | Example News", firstHeading: "The Plan") == "The Plan")
        #expect(HTMLTextExtractor.title(pageTitle: "The Plan", firstHeading: "Something Else") == "The Plan")
        #expect(HTMLTextExtractor.title(pageTitle: nil, firstHeading: "The Plan") == nil)
    }

    @Test func titleFallsBackToTheLeadingHeading() throws {
        let result = try HTMLTextExtractor.extract(html: "<body><h1>Only Heading</h1><p>Text.</p></body>")
        #expect(result.title == "Only Heading")
        #expect(try HTMLTextExtractor.extract(html: "<p>Text.</p><h1>Late</h1>").title == nil)
    }

    // MARK: - The page's own text

    @Test func readsOnlyTheMainContent() {
        let html = """
        <html><head><title>T</title></head><body>
        <header>Site name</header><main><p>Inside.</p></main><footer>Copyright</footer>
        </body></html>
        """
        #expect(HTMLTextExtractor.readableSection(of: html) == "<p>Inside.</p>")
        let article = "<body><nav>Menu</nav><article><p>Story.</p></article><p>Comments</p></body>"
        #expect(HTMLTextExtractor.readableSection(of: article) == "<p>Story.</p>")
        let two = "<body><article>One</article><article>Two</article></body>"
        #expect(HTMLTextExtractor.readableSection(of: two) == "<article>One</article><article>Two</article></body>")
        #expect(HTMLTextExtractor.readableSection(of: "<p>Fragment.</p>") == "<p>Fragment.</p>")
    }

    @Test func pageChromeIsSkipped() throws {
        let html = """
        <body>
        <nav><a href="/">Home</a></nav>
        <script>var x = "<p>no</p>";</script><style>p { color: red }</style>
        <p>Read <b>this</b>.<br>And this.</p>
        <form><label>Search</label><input type="text"><button>Go</button></form>
        <aside>Related</aside><svg><title>Logo</title><text>SVG</text></svg>
        <footer>Footer</footer>
        </body>
        """
        #expect(try HTMLTextExtractor.extract(html: html).words == ["Read", "this.", "And", "this."])
    }

    // MARK: - Structure

    @Test func headingsAreChapters() throws {
        let html = """
        <body><h1>Guide</h1><p>Intro.</p><h2 id="a">Part <em>One</em></h2><p>Body 2000</p><p>BCE text.</p>
        <ul><li>First</li><li>Second</li></ul></body>
        """
        #expect(Self.blocks(html) == [
            TextBlock("Guide", headingLevel: 1),
            TextBlock("Intro."),
            TextBlock("Part One", headingLevel: 2),
            TextBlock("Body 2000"),
            TextBlock("BCE text."),
            TextBlock("First"),
            TextBlock("Second"),
        ])
        let result = try HTMLTextExtractor.extract(html: html)
        #expect(result.chapters == [Chapter(title: "Guide", wordIndex: 0), Chapter(title: "Part One", wordIndex: 2)])
        #expect(result.words.contains("2000"))
        #expect(result.blockEnds.kind(at: 5) == .block)
    }

    @Test func tablesAreCells() throws {
        let html = """
        <p>Before.</p>
        <table><tr><th>Name</th><th>Age</th></tr>
        <tr><td><p>Ada</p><p>Lovelace</p></td><td>36</td></tr></table>
        <p>After.</p>
        """
        #expect(Self.blocks(html) == [
            TextBlock("Before."),
            TextBlock("Name", isTableCell: true, startsTable: true),
            TextBlock("Age", isTableCell: true),
            TextBlock("Ada", isInTable: true),
            TextBlock("Lovelace", isTableCell: true),
            TextBlock("36", isTableCell: true),
            TextBlock("After."),
        ])
        let result = try HTMLTextExtractor.extract(html: html)
        #expect(result.words == ["Before.", "Name", "Age", "Ada", "Lovelace", "36", "After."])
        #expect(result.blockEnds.kind(at: 1) == .cell)
        #expect(result.blockEnds.kind(at: 5) == .block)
    }

    // MARK: - Decoding

    @Test func decodesByMarkAndDeclaration() {
        let cafe = "<p>Caf\u{E9}</p>"
        #expect(HTMLTextExtractor.decode(Data([0xEF, 0xBB, 0xBF]) + Data(cafe.utf8)) == cafe)
        #expect(HTMLTextExtractor.decode(Data([0xFF, 0xFE]) + cafe.data(using: .utf16LittleEndian)!) == cafe)
        #expect(HTMLTextExtractor.decode(Data(cafe.utf8)) == cafe)

        let latin = #"<meta charset="iso-8859-1"><p>Caf"#.data(using: .ascii)! + Data([0x93, 0xE9, 0x94])
        #expect(HTMLTextExtractor.decode(latin) == "<meta charset=\"iso-8859-1\"><p>Caf\u{201C}\u{E9}\u{201D}")

        let cyrillic = #"<?xml version="1.0" encoding="windows-1251"?><p>"#.data(using: .ascii)! + Data([0xCF, 0xF0, 0xE8])
        #expect(HTMLTextExtractor.decode(cyrillic).hasSuffix("\u{41F}\u{440}\u{438}"))

        let undeclared = "<p>Caf".data(using: .ascii)! + Data([0xE9])
        #expect(HTMLTextExtractor.decode(undeclared) == "<p>Caf\u{E9}")

        let declared = "Caf".data(using: .ascii)! + Data([0xE9])
        #expect(HTMLTextExtractor.decode(declared, declaredEncoding: "ISO-8859-1") == "Caf\u{E9}")
    }

    // MARK: - Web archives

    private static func webArchive(_ text: String, mimeType: String, encoding: String? = "UTF-8") throws -> Data {
        var resource: [String: Any] = [
            "WebResourceData": Data(text.utf8),
            "WebResourceMIMEType": mimeType,
            "WebResourceURL": "https://example.com/page",
        ]
        if let encoding { resource["WebResourceTextEncodingName"] = encoding }
        return try PropertyListSerialization.data(
            fromPropertyList: ["WebMainResource": resource, "WebSubresources": [] as [Any]],
            format: .binary, options: 0
        )
    }

    @Test func readsAWebArchive() throws {
        let html = try HTMLTextExtractor.webArchiveHTML(Self.webArchive(
            "<html><head><title>Saved</title></head><body><p>Kept page.</p></body></html>", mimeType: "text/html"
        ))
        let result = try HTMLTextExtractor.extract(html: html)
        #expect(result.title == "Saved")
        #expect(result.words == ["Kept", "page."])

        let text = try HTMLTextExtractor.webArchiveHTML(Self.webArchive("One <two>.\n\nThree.", mimeType: "text/plain"))
        #expect(Self.blocks(text) == [TextBlock("One <two>."), TextBlock("Three.")])

        #expect(throws: DocumentImportError.noReadableText) {
            try HTMLTextExtractor.webArchiveHTML(Self.webArchive("x", mimeType: "image/png"))
        }
        #expect(throws: DocumentImportError.noReadableText) {
            try HTMLTextExtractor.webArchiveHTML(Data("<p>Not an archive</p>".utf8))
        }
    }

    @Test func cancellationStopsReading() async {
        let task = Task<Void, Error> {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try HTMLTextExtractor.extract(html: "<p>Text.</p>")
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    // MARK: - Import pipeline

    @Test func importsAnHTMLFile() throws {
        let html = """
        <!DOCTYPE html><html><head><meta charset="utf-8"><title>Field Notes – Example</title></head>
        <body><nav>Menu</nav><main><h1>Field Notes</h1><p>It works.</p></main></body></html>
        """
        let url = FileManager.default.temporaryDirectory.appending(path: "notes-\(UUID().uuidString).html")
        try Data(html.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let result = try DocumentImportPipeline.extractWordsAndChapters(from: url)
        #expect(result.sourceType == .html)
        #expect(result.title == "Field Notes")
        #expect(result.words == ["Field", "Notes", "It", "works."])
        #expect(result.chapters == [Chapter(title: "Field Notes", wordIndex: 0)])
        #expect(result.complexityScores.count == result.words.count)
        #expect(result.blockEnds.kind(at: 1) == .block)
    }

    @Test func importsAWebArchiveFile() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "page-\(UUID().uuidString).webarchive")
        try Self.webArchive("<p>Archived words.</p>", mimeType: "text/html").write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let result = try DocumentImportPipeline.extractWordsAndChapters(from: url)
        #expect(result.sourceType == .webArchive)
        #expect(result.words == ["Archived", "words."])
        #expect(result.title == nil)
    }

    // MARK: - Author and Project Gutenberg

    @Test func theHeadsAuthorMetaNamesTheAuthor() throws {
        let page = #"<html><head><meta charset="utf-8"><meta content="Jane Austen &amp; Co" name="Author"></head>"#
            + "<body><p>Text.</p></body></html>"
        #expect(try HTMLTextExtractor.extract(html: page).author == "Jane Austen & Co")
        // A site's account name isn't an author, and neither is a tag in the body.
        #expect(HTMLTextExtractor.author(in: #"<head><meta name="author" content="admin"></head>"#) == nil)
        #expect(HTMLTextExtractor.author(in: #"<head></head><body><meta name="author" content="Jane Austen"></body>"#) == nil)
        #expect(try HTMLTextExtractor.extract(html: "<p>Text.</p>").author == nil)
    }

    @Test func projectGutenbergsHeaderIsLeftOutWhenCleaning() throws {
        let page = """
        <body><section class="pg-boilerplate pgheader" id="pg-header"><h2>The Project Gutenberg eBook of Emma</h2>\
        <p>This ebook is for the use of anyone anywhere.</p></section><h1>Emma</h1><p>Emma Woodhouse, handsome.</p></body>
        """
        let cleaned = try HTMLTextExtractor.extract(html: page, removingGutenbergBoilerplate: true)
        #expect(cleaned.words == ["Emma", "Emma", "Woodhouse,", "handsome."])
        #expect(cleaned.chapters.map(\.title) == ["Emma"])
        #expect(try HTMLTextExtractor.extract(html: page).words.count > cleaned.words.count)
    }
}
