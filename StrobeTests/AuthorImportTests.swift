import Foundation
import Testing
@testable import Strobe

/// Who wrote a document, as each importer reads it: an EPUB's creators,
/// Markdown front matter, and a web page's byline through the share inbox.
struct AuthorImportTests {

    // MARK: - EPUB

    private static func opf(_ metadata: String) -> Data {
        Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" xmlns:opf="http://www.idpf.org/2007/opf" version="3.0">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:title>Book</dc:title>
            \(metadata)
          </metadata>
          <manifest><item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/></manifest>
          <spine><itemref idref="c1"/></spine>
        </package>
        """.utf8)
    }

    @Test func epubOneCreator() {
        #expect(EPUBTextExtractor.author(inOPF: Self.opf("<dc:creator>Jane Austen</dc:creator>")) == "Jane Austen")
    }

    @Test func epubWithoutCreatorsHasNoAuthor() {
        #expect(EPUBTextExtractor.author(inOPF: Self.opf("")) == nil)
        #expect(EPUBTextExtractor.author(inOPF: Self.opf("<dc:creator>  </dc:creator>")) == nil)
        #expect(EPUBTextExtractor.author(inOPF: Self.opf("<dc:creator>Unknown</dc:creator>")) == nil)
    }

    @Test func epub2RolesKeepAuthorsOnly() {
        let data = Self.opf("""
        <dc:creator opf:role="trl">Constance Garnett</dc:creator>
        <dc:creator opf:role="aut" opf:file-as="Tolstoy, Leo">Leo Tolstoy</dc:creator>
        <dc:creator opf:role="ill">Some Illustrator</dc:creator>
        """)
        #expect(EPUBTextExtractor.author(inOPF: data) == "Leo Tolstoy")
    }

    @Test func epub3RefinedRolesKeepAuthorsOnly() {
        let data = Self.opf("""
        <dc:creator id="ed">Ann Editor</dc:creator>
        <meta refines="#ed" property="role" scheme="marc:relators">edt</meta>
        <dc:creator id="a1">Neil Gaiman</dc:creator>
        <meta refines="#a1" property="role" scheme="marc:relators">aut</meta>
        <dc:creator id="a2">Terry Pratchett</dc:creator>
        <meta refines="#a2" property="role" scheme="marc:relators">aut</meta>
        """)
        #expect(EPUBTextExtractor.author(inOPF: data) == "Neil Gaiman and Terry Pratchett")
    }

    @Test func creatorsWithoutRolesCountWhenNoneIsMarkedAnAuthor() {
        let data = Self.opf("""
        <dc:creator>Ada Lovelace</dc:creator>
        <dc:creator opf:role="edt">Ann Editor</dc:creator>
        <dc:creator>Charles Babbage</dc:creator>
        """)
        #expect(EPUBTextExtractor.author(inOPF: data) == "Ada Lovelace and Charles Babbage")
        // An editor alone isn't the author.
        #expect(EPUBTextExtractor.author(inOPF: Self.opf(#"<dc:creator opf:role="edt">Ann Editor</dc:creator>"#)) == nil)
    }

    @Test func epub3DisplaySequenceOrdersCreators() {
        let data = Self.opf("""
        <dc:creator id="b">Second Writer</dc:creator>
        <meta refines="#b" property="display-seq">2</meta>
        <dc:creator id="a">First Writer</dc:creator>
        <meta refines="#a" property="display-seq">1</meta>
        <dc:creator id="c">Third Writer</dc:creator>
        """)
        #expect(EPUBTextExtractor.author(inOPF: data) == "First Writer, Second Writer, and Third Writer")
    }

    @Test func sortFormsTurnAround() {
        // Marked as the sort form by `file-as`, in either EPUB version.
        let marked = Self.opf(#"<dc:creator opf:file-as="Le Guin, Ursula K.">Le Guin, Ursula K.</dc:creator>"#)
        #expect(EPUBTextExtractor.author(inOPF: marked) == "Ursula K. Le Guin")
        let refined = Self.opf("""
        <dc:creator id="c">Le Guin, Ursula K.</dc:creator>
        <meta refines="#c" property="file-as">Le Guin, Ursula K.</meta>
        """)
        #expect(EPUBTextExtractor.author(inOPF: refined) == "Ursula K. Le Guin")
        // Only a sort form given.
        #expect(EPUBTextExtractor.author(inOPF: Self.opf(#"<dc:creator opf:file-as="Austen, Jane"></dc:creator>"#)) == "Jane Austen")
        // The display form wins over the sort form.
        #expect(EPUBTextExtractor.author(inOPF: Self.opf(#"<dc:creator opf:file-as="Austen, Jane">Jane Austen</dc:creator>"#)) == "Jane Austen")
    }

    @Test func repeatedCreatorsShowOnce() {
        let data = Self.opf("""
        <dc:creator>Jane Austen</dc:creator>
        <dc:creator>JANE AUSTEN</dc:creator>
        """)
        #expect(EPUBTextExtractor.author(inOPF: data) == "Jane Austen")
    }

    @Test func arabicCreators() {
        let data = Self.opf("""
        <dc:creator>طه حسين</dc:creator>
        <dc:creator>توفيق الحكيم</dc:creator>
        """)
        #expect(EPUBTextExtractor.author(inOPF: data) == "طه حسين وتوفيق الحكيم")
    }

    // MARK: - Markdown front matter

    private func author(_ markdown: String) throws -> String? {
        try MarkdownTextExtractor.extractWordsAndChapters(from: markdown).author
    }

    @Test func yamlAuthorString() throws {
        #expect(try author("---\ntitle: Notes\nauthor: Jane Doe\n---\nBody text.") == "Jane Doe")
        #expect(try author("---\nauthor: \"Doe, Jane\" # sort form\n---\nBody text.") == "Jane Doe")
        #expect(try author("---\nAuthor: 'O''Brien, Flann'\n---\nBody text.") == "Flann O'Brien")
    }

    @Test func yamlAuthorLists() throws {
        #expect(try author("---\nauthors: [Ann Lee, \"Bo Diaz\"]\n---\nBody text.") == "Ann Lee and Bo Diaz")
        #expect(try author("---\nauthors:\n  - Ann Lee\n  - Bo Diaz\n  - Cy Ng\n---\nBody text.")
            == "Ann Lee, Bo Diaz, and Cy Ng")
        // Top-level sequence items, as many editors write them.
        #expect(try author("---\nauthor:\n- Ann Lee\n- Bo Diaz\ntags: [a]\n---\nBody text.") == "Ann Lee and Bo Diaz")
    }

    @Test func yamlAuthorMappings() throws {
        #expect(try author("---\nauthor:\n  name: Ann Lee\n  url: https://example.com\n---\nBody text.") == "Ann Lee")
        #expect(try author("""
        ---
        authors:
          - name: Ann Lee
            affiliation: Somewhere
          - url: https://example.com
            name: Bo Diaz
          - {name: Cy Ng, email: cy@example.com}
        ---
        Body text.
        """) == "Ann Lee, Bo Diaz, and Cy Ng")
        #expect(try author("---\nauthor:\n  - given: Ada\n    family: Lovelace\n---\nBody text.") == "Ada Lovelace")
        #expect(try author("---\nauthors: [{name: Ann Lee}, {name: Bo Diaz}]\n---\nBody text.") == "Ann Lee and Bo Diaz")
    }

    @Test func tomlAuthors() throws {
        #expect(try author("+++\ntitle = \"Notes\"\nauthor = \"Jane Doe\"\n+++\nBody text.") == "Jane Doe")
        #expect(try author("+++\nauthors = [\"Ann Lee\", 'Bo Diaz']\n+++\nBody text.") == "Ann Lee and Bo Diaz")
        #expect(try author("+++\nauthors = [\n  \"Ann Lee\",\n  \"Bo Diaz\",\n]\n+++\nBody text.") == "Ann Lee and Bo Diaz")
        #expect(try author("+++\nauthors = [{ name = \"Ann Lee\" }]\n+++\nBody text.") == "Ann Lee")
        #expect(try author("+++\ntitle = \"Notes\"\n[author]\nname = \"Ann Lee\"\n+++\nBody text.") == "Ann Lee")
        #expect(try author("""
        +++
        title = "Notes"
        [[authors]]
        name = "Ann Lee"
        [[authors]]
        name = "Bo Diaz"
        [params]
        name = "Not an author"
        +++
        Body text.
        """) == "Ann Lee and Bo Diaz")
    }

    @Test func frontMatterWithoutAnAuthor() throws {
        #expect(try author("---\ntitle: Notes\n---\nBody text.") == nil)
        #expect(try author("---\nauthor:\n---\nBody text.") == nil)
        #expect(try author("---\nauthor: Unknown\n---\nBody text.") == nil)
        #expect(try author("No front matter at all.") == nil)
        // A key that only starts like `author`.
        #expect(try author("---\nauthorship: shared\n---\nBody text.") == nil)
        // TOML keys inside another table belong to it.
        #expect(try author("+++\n[params]\nauthor = \"Jane Doe\"\n+++\nBody text.") == nil)
    }

    @Test func frontMatterStillGivesTitleAndBody() {
        let split = MarkdownFrontMatter.split("---\ntitle: Notes\nauthor: Jane Doe\n---\nBody text.")
        #expect(split.title == "Notes")
        #expect(split.body == "Body text.")
        #expect(split.authors == ["Jane Doe"])
    }

    // MARK: - Web bylines

    @Test func aPagesBylineTravelsWithTheArticle() throws {
        let shared = try #require(SharedItem(pageResults: [
            SharedItem.PageKey.text: "It started with a single page.",
            SharedItem.PageKey.url: "https://example.com/story",
            SharedItem.PageKey.isSelection: false,
            SharedItem.PageKey.byline: "  Jane Doe;\n John Roe ",
        ]))
        #expect(shared.author == "Jane Doe; John Roe")
        #expect(AuthorNames.webByline(shared.author) == "Jane Doe and John Roe")
    }

    @Test func aSelectionOrAPageWithoutABylineHasNone() throws {
        let selection = try #require(SharedItem(pageResults: [
            SharedItem.PageKey.text: "Just this paragraph.",
            SharedItem.PageKey.isSelection: true,
            SharedItem.PageKey.byline: "Jane Doe",
        ]))
        #expect(selection.author == nil)
        let page = try #require(SharedItem(pageResults: [
            SharedItem.PageKey.text: "Words.",
            SharedItem.PageKey.byline: "   ",
        ]))
        #expect(page.author == nil)
    }

    /// An app and a share extension of different versions read each
    /// other's items: one written before bylines decodes without one, and
    /// one with a byline decodes in a build that doesn't know the key.
    @Test func sharedItemsDecodeAcrossVersions() throws {
        let older = Data("""
        {"id":"6F1E3A52-9A5B-4C34-9E7C-2B4B1A0C9D11","source":"webPage","title":"T","text":"Words.",
         "sourceURL":"https://example.com/a","dateShared":0}
        """.utf8)
        let item = try JSONDecoder().decode(SharedItem.self, from: older)
        #expect(item.author == nil)

        var withByline = item
        withByline.author = "Jane Doe"
        let encoded = try JSONEncoder().encode(withByline)
        #expect(try JSONDecoder().decode(SharedItem.self, from: encoded) == withByline)

        // An older build's decoder reads the keys it knows and passes over
        // the rest: the new item only adds one.
        let keys = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any]).keys
        #expect(Set(keys) == ["id", "source", "title", "text", "sourceURL", "author", "dateShared"])
    }
}
