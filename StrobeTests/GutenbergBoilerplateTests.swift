import Foundation
import Testing
@testable import Strobe

struct GutenbergBoilerplateTests {

    // MARK: - Plain text

    private let plainText = """
    The Project Gutenberg eBook of Test Book

    This ebook is for the use of anyone anywhere in the United States and
    most other parts of the world at no cost and with almost no restrictions
    whatsoever.

    Title: Test Book

    Release date: January 1, 2001 [eBook #12345]

    *** START OF THE PROJECT GUTENBERG EBOOK TEST BOOK ***

    Produced by Some Volunteers and the Online Distributed
    Proofreading Team

    CHAPTER I

    It was a bright cold day in April.

    THE END

    End of the Project Gutenberg EBook of Test Book

    *** END OF THE PROJECT GUTENBERG EBOOK TEST BOOK ***

    Updated editions will replace the previous one. The Project Gutenberg
    License applies to this work. Please donate.
    """

    @Test func plainTextKeepsOnlyTheBook() throws {
        let book = try #require(GutenbergBoilerplate.book(in: plainText))
        #expect(book.trimmingCharacters(in: .whitespacesAndNewlines)
            == "CHAPTER I\n\nIt was a bright cold day in April.\n\nTHE END")
    }

    @Test func plainTextImportReadsAsTheBook() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(plainText.utf8).write(to: url)

        let result = try DocumentImportPipeline.extractWordsAndChapters(from: url, cleaningLevel: .standard)
        #expect(result.words.first == "CHAPTER")
        #expect(result.words.last == "END")
        #expect(!result.words.contains { $0.localizedCaseInsensitiveContains("gutenberg") })
    }

    @Test func cleaningOffKeepsEverything() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(plainText.utf8).write(to: url)

        let result = try DocumentImportPipeline.extractWordsAndChapters(from: url, cleaningLevel: .none)
        #expect(result.words.first == "The")
        #expect(result.words.last == "donate.")
    }

    @Test func startWithoutEndKeepsTheText() {
        let text = """
        The Project Gutenberg eBook of Test Book

        *** START OF THE PROJECT GUTENBERG EBOOK TEST BOOK ***

        It was a bright cold day in April.
        """
        #expect(GutenbergBoilerplate.book(in: text) == nil)
    }

    @Test func aBookThatMentionsProjectGutenbergKeepsItsText() {
        let text = """
        She found the novel on Project Gutenberg, at the start of the project.

        The end of Project Gutenberg's founder's story came later.
        """
        #expect(GutenbergBoilerplate.book(in: text) == nil)
    }

    @Test func endBeforeStartKeepsTheText() {
        let text = """
        *** END OF THE PROJECT GUTENBERG EBOOK TEST ***

        Words of the book.

        *** START OF THE PROJECT GUTENBERG EBOOK TEST ***
        """
        #expect(GutenbergBoilerplate.book(in: text) == nil)
    }

    @Test func textAfterTheEndThatIsNotTheLicenseKeepsTheText() {
        let text = """
        The Project Gutenberg eBook of Test

        *** START OF THE PROJECT GUTENBERG EBOOK TEST ***

        Words of the book.

        *** END OF THE PROJECT GUTENBERG EBOOK TEST ***

        An appendix that is still the book.
        """
        #expect(GutenbergBoilerplate.book(in: text) == nil)
    }

    @Test func aLongTextBeforeTheStartMarkerKeepsTheText() {
        let text = String(repeating: "Project Gutenberg words ", count: 2_000)
            + "\n\n*** START OF THE PROJECT GUTENBERG EBOOK TEST ***\n\nBook.\n\n"
            + "*** END OF THE PROJECT GUTENBERG EBOOK TEST ***\n\nProject Gutenberg license."
        #expect(GutenbergBoilerplate.book(in: text) == nil)
    }

    @Test func olderMarkersWrapAndVary() throws {
        let text = """
        The Project Gutenberg Etext of An Old Title

        ***START OF THIS PROJECT GUTENBERG EBOOK AN OLD
        TITLE***

        Book text here.

        *** END OF THIS PROJECT GUTENBERG ETEXT AN OLD TITLE ***

        *** END: FULL LICENSE *** Project Gutenberg
        """
        let book = try #require(GutenbergBoilerplate.book(in: text))
        #expect(book.trimmingCharacters(in: .whitespacesAndNewlines) == "Book text here.")
    }

    @Test func smallPrintHeader() throws {
        let text = """
        The Project Gutenberg Etext of An Old Title

        This is the small print of Project Gutenberg.

        *END*THE SMALL PRINT! FOR PUBLIC DOMAIN ETEXTS*Ver.04.29.93*END*

        Book text here.

        End of Project Gutenberg's An Old Title
        """
        let book = try #require(GutenbergBoilerplate.book(in: text))
        #expect(book.trimmingCharacters(in: .whitespacesAndNewlines) == "Book text here.")
    }

    // MARK: - EPUB content documents

    private let headerAndFooterPage = """
    <html><body>
    <header class="pg-boilerplate pgheader" id="pg-header"><h2 id="pg-header-heading">The Project Gutenberg eBook of Test</h2>
    <div id="pg-start-separator"><span>*** START OF THE PROJECT GUTENBERG EBOOK TEST ***</span></div></header>
    <h1 id="ch1">Chapter One</h1><p>Call me Ishmael.</p>
    <footer class="pg-boilerplate pgheader" id="pg-footer"><div id="pg-end-separator"><span>*** END OF THE PROJECT GUTENBERG EBOOK TEST ***</span></div>
    <section><h2 id="pg-footer-heading">The Full Project Gutenberg License</h2><p>Please read this.</p></section></footer>
    </body></html>
    """

    private func words(in content: EPUBContent) -> [String] {
        var words: [String] = []
        var carry: String?
        _ = content.appendWords(cleanedText: content.text, into: &words, carry: &carry)
        if let carry { words.append(carry) }
        return words
    }

    @Test func epubHeaderAndFooterElementsAreRemoved() {
        let content = EPUBContent.parse(Data(headerAndFooterPage.utf8), removingGutenbergBoilerplate: true)
        #expect(words(in: content) == ["Chapter", "One", "Call", "me", "Ishmael."])
        #expect(content.headings.map { $0.title } == ["Chapter One"])
        #expect(Set(content.anchors.keys) == ["ch1"])
        #expect((content.text as NSString).length == (EPUBContent.parse(Data(headerAndFooterPage.utf8)).text as NSString).length)
    }

    @Test func epubElementsStayWithoutRemoval() {
        let content = EPUBContent.parse(Data(headerAndFooterPage.utf8))
        #expect(content.text.contains("Project Gutenberg"))
        #expect(content.anchors["pg-header-heading"] != nil)
    }

    @Test func epubNestedSameNameElementsCloseTheRightOne() {
        let page = """
        <body><section id="pg-header"><section><p>Project Gutenberg header</p></section>
        <p>More header</p></section><p>Book text.</p></body>
        """
        let content = EPUBContent.parse(Data(page.utf8), removingGutenbergBoilerplate: true)
        #expect(words(in: content) == ["Book", "text."])
    }

    @Test func epubElementThatIsNotProjectGutenbergsStays() {
        let page = #"<body><div id="pg-header">Running head</div><p>Book text.</p></body>"#
        let content = EPUBContent.parse(Data(page.utf8), removingGutenbergBoilerplate: true)
        #expect(words(in: content) == ["Running", "head", "Book", "text."])
    }

    @Test func epubUnclosedElementStays() {
        let page = #"<body><section id="pg-header">The Project Gutenberg eBook<p>Book text.</p></body>"#
        let content = EPUBContent.parse(Data(page.utf8), removingGutenbergBoilerplate: true)
        #expect(words(in: content).suffix(2) == ["Book", "text."])
    }

    // MARK: - Whole EPUBs

    private let container = """
    <?xml version="1.0" encoding="UTF-8"?>
    <container version="1.0"><rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
    </rootfiles></container>
    """

    private func opf(withNav: Bool) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <package version="3.0">
          <metadata><dc:title>Test Book</dc:title></metadata>
          <manifest>
            \(withNav ? #"<item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>"# : "")
            <item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/>
            <item id="c2" href="c2.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine><itemref idref="c1"/><itemref idref="c2"/></spine>
        </package>
        """
    }

    private func importEPUB(
        _ files: [(name: String, content: String)], cleaningLevel: TextCleaningLevel
    ) throws -> EPUBExtractionResult {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).epub")
        defer { try? FileManager.default.removeItem(at: url) }
        let entries = [("mimetype", "application/epub+zip"), ("META-INF/container.xml", container)] + files.map { ($0.name, $0.content) }
        try storedZIP(entries.map { ($0.0, Data($0.1.utf8)) }).write(to: url)
        return try EPUBTextExtractor.extractWordsAndChapters(from: url, cleaningLevel: cleaningLevel)
    }

    private let modernFiles: [(name: String, content: String)] = [
        ("OEBPS/nav.xhtml", """
        <html xmlns="http://www.w3.org/1999/xhtml"><body><nav epub:type="toc"><ol>
        <li><a href="c1.xhtml#pg-header-heading">The Project Gutenberg eBook of Test Book</a></li>
        <li><a href="c1.xhtml#ch1">Chapter One</a></li>
        <li><a href="c2.xhtml#ch2">Chapter Two</a></li>
        <li><a href="c2.xhtml#pg-footer-heading">THE FULL PROJECT GUTENBERG LICENSE</a></li>
        </ol></nav></body></html>
        """),
        ("OEBPS/c1.xhtml", """
        <html><body>
        <section class="pg-boilerplate pgheader" id="pg-header"><h2 id="pg-header-heading">The Project Gutenberg eBook of Test Book</h2>
        <p>This ebook is for the use of anyone anywhere.</p>
        <div id="pg-start-separator"><span>*** START OF THE PROJECT GUTENBERG EBOOK TEST BOOK ***</span></div></section>
        <h1 id="ch1">Chapter One</h1><p>Call me Ishmael.</p>
        </body></html>
        """),
        ("OEBPS/c2.xhtml", """
        <html><body>
        <h1 id="ch2">Chapter Two</h1><p>Some years ago.</p>
        <section class="pg-boilerplate pgheader" id="pg-footer"><div id="pg-end-separator"><span>*** END OF THE PROJECT GUTENBERG EBOOK TEST BOOK ***</span></div>
        <h2 id="pg-footer-heading">THE FULL PROJECT GUTENBERG LICENSE</h2><p>Please read this before you distribute.</p></section>
        </body></html>
        """),
    ]

    @Test func modernEPUBReadsAsTheBook() throws {
        let result = try importEPUB([("OEBPS/content.opf", opf(withNav: true))] + modernFiles, cleaningLevel: .standard)
        #expect(result.title == "Test Book")
        #expect(result.words == ["Chapter", "One", "Call", "me", "Ishmael.", "Chapter", "Two", "Some", "years", "ago."])
        #expect(result.chapters.map(\.title) == ["Chapter One", "Chapter Two"])
        #expect(result.chapters.map(\.wordIndex) == [0, 5])
        #expect(result.blockEnds.kind(at: 4) == .block)
        #expect(result.blockEnds.kind(at: 9) == .block)
    }

    @Test func modernEPUBKeepsEverythingWithCleaningOff() throws {
        let result = try importEPUB([("OEBPS/content.opf", opf(withNav: true))] + modernFiles, cleaningLevel: .none)
        #expect(result.words.contains("Gutenberg"))
        #expect(result.chapters.first?.title == "The Project Gutenberg eBook of Test Book")
    }

    @Test func olderEPUBWithMarkerLinesReadsAsTheBook() throws {
        let files: [(name: String, content: String)] = [
            ("OEBPS/content.opf", opf(withNav: false)),
            ("OEBPS/c1.xhtml", """
            <html><body>
            <p>The Project Gutenberg EBook of Test Book, by Someone</p>
            <p>This eBook is for the use of anyone anywhere at no cost.</p>
            <p>*** START OF THIS PROJECT GUTENBERG EBOOK TEST BOOK ***</p>
            <h1 id="ch1">Chapter One</h1><p>Call me Ishmael.</p>
            </body></html>
            """),
            ("OEBPS/c2.xhtml", """
            <html><body>
            <h1 id="ch2">Chapter Two</h1><p>Some years ago.</p>
            <p>*** END OF THIS PROJECT GUTENBERG EBOOK TEST BOOK ***</p>
            <h2>THE FULL PROJECT GUTENBERG LICENSE</h2><p>Please read this before you distribute.</p>
            </body></html>
            """),
        ]
        let result = try importEPUB(files, cleaningLevel: .standard)
        #expect(result.words == ["Chapter", "One", "Call", "me", "Ishmael.", "Chapter", "Two", "Some", "years", "ago."])
        #expect(result.chapters.map(\.title) == ["Chapter One", "Chapter Two"])
        #expect(result.chapters.map(\.wordIndex) == [0, 5])
    }

    /// A ZIP archive of stored (uncompressed) entries with a central directory.
    private func storedZIP(_ entries: [(name: String, content: Data)]) -> Data {
        func le16(_ value: Int) -> Data { withUnsafeBytes(of: UInt16(value).littleEndian) { Data($0) } }
        func le32(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) } }
        var zip = Data()
        var central = Data()
        for entry in entries {
            let name = Data(entry.name.utf8)
            let offset = zip.count
            zip += le32(0x04034b50) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0)
            zip += le32(entry.content.count) + le32(entry.content.count) + le16(name.count) + le16(0)
            zip += name + entry.content
            central += le32(0x02014b50) + le16(20) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0)
            central += le32(entry.content.count) + le32(entry.content.count) + le16(name.count)
            central += le16(0) + le16(0) + le16(0) + le16(0) + le32(0) + le32(offset) + name
        }
        let centralOffset = zip.count
        zip += central
        zip += le32(0x06054b50) + le16(0) + le16(0) + le16(entries.count) + le16(entries.count)
        zip += le32(central.count) + le32(centralOffset) + le16(0)
        return zip
    }
}
