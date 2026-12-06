import Foundation
import Testing
internal import UniformTypeIdentifiers
@testable import Strobe

struct DOCXImportTests {

    // MARK: - Fixtures

    private static let namespaces = [
        #"xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main""#,
        #"xmlns:mc="http://schemas.openxmlformats.org/markup-compatibility/2006""#,
        #"xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing""#,
        #"xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main""#,
        #"xmlns:wps="http://schemas.microsoft.com/office/word/2010/wordprocessingShape""#,
        #"xmlns:v="urn:schemas-microsoft-com:vml""#,
        #"xmlns:m="http://schemas.openxmlformats.org/officeDocument/2006/math""#,
    ].joined(separator: " ")

    private static func document(_ body: String) -> Data {
        Data(#"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document \#(namespaces)><w:body>\#(body)</w:body></w:document>"#.utf8)
    }

    private static func part(_ root: String, _ content: String) -> Data {
        Data(#"<?xml version="1.0" encoding="UTF-8"?><w:\#(root) \#(namespaces)>\#(content)</w:\#(root)>"#.utf8)
    }

    /// A paragraph of one run, in `style` if given.
    private static func p(_ text: String, style: String? = nil, list: (id: Int, level: Int)? = nil) -> String {
        var properties = ""
        if let style { properties += #"<w:pStyle w:val="\#(style)"/>"# }
        if let list { properties += #"<w:numPr><w:ilvl w:val="\#(list.level)"/><w:numId w:val="\#(list.id)"/></w:numPr>"# }
        let pPr = properties.isEmpty ? "" : "<w:pPr>\(properties)</w:pPr>"
        let run = text.isEmpty ? "" : #"<w:r><w:t xml:space="preserve">\#(text)</w:t></w:r>"#
        return "<w:p>\(pPr)\(run)</w:p>"
    }

    private static func style(_ id: String, name: String, basedOn: String? = nil, outlineLevel: Int? = nil) -> String {
        let base = basedOn.map { #"<w:basedOn w:val="\#($0)"/>"# } ?? ""
        let outline = outlineLevel.map { #"<w:pPr><w:outlineLvl w:val="\#($0)"/></w:pPr>"# } ?? ""
        return #"<w:style w:type="paragraph" w:styleId="\#(id)"><w:name w:val="\#(name)"/>\#(base)\#(outline)</w:style>"#
    }

    private static func blocks(
        _ body: String, styles: String? = nil, numbering: String? = nil,
        footnotes: String? = nil, endnotes: String? = nil
    ) throws -> [TextBlock] {
        try DOCXTextExtractor.read(DOCXTextExtractor.DOCXParts(
            document: document(body),
            styles: styles.map { part("styles", $0) },
            numbering: numbering.map { part("numbering", $0) },
            footnotes: footnotes.map { part("footnotes", $0) },
            endnotes: endnotes.map { part("endnotes", $0) }
        )).blocks
    }

    // MARK: - Detection

    @Test func detectsWordDocuments() throws {
        let url = URL(fileURLWithPath: "/tmp/report.docx")
        #expect(DocumentImportPipeline.resolveSourceType(for: url) == .docx)
        #expect(DocumentImportPipeline.resolveSourceType(for: URL(fileURLWithPath: "/tmp/REPORT.DOCX")) == .docx)
        let type = try #require(DocumentImportPipeline.wordDocumentType)
        #expect(DocumentImportPipeline.resolveSourceType(for: URL(fileURLWithPath: "/tmp/report"), detectedContentType: type) == .docx)
        #expect(DocumentImportPipeline.supportedContentTypes.contains(type))
        #expect(DocumentImportPipeline.resolveTitle(metadataTitle: nil, fileName: "annual_report.docx") == "Annual Report")
    }

    @Test func wordDocumentsAreLabeledDOCX() {
        #expect(DocumentKind(fileName: "Report.docx") == .word)
        #expect(DocumentKind.word.label == "DOCX")
        #expect(LikelyDuplicates.fileNameKey("Report.DOCX") == "report.docx")
    }

    // MARK: - Headings

    @Test func headingsComeFromOutlineLevelsAndHeadingNames() throws {
        let styles = [
            Self.style("Titre1", name: "Titre 1", outlineLevel: 0),
            Self.style("Titre2", name: "Titre 2", outlineLevel: 1),
            Self.style("Custom", name: "My Section", basedOn: "Titre2"),
            Self.style("Heading3", name: "heading 3"),
        ].joined()
        let body = Self.p("Introduction", style: "Titre1")
            + #"<w:p><w:r><w:t xml:space="preserve">First </w:t></w:r><w:r><w:rPr><w:b/></w:rPr><w:t>paragraph.</w:t></w:r></w:p>"#
            + Self.p("Details", style: "Custom")
            + Self.p("Named", style: "Heading3")
            + #"<w:p><w:pPr><w:outlineLvl w:val="1"/></w:pPr><w:r><w:t>Direct</w:t></w:r></w:p>"#
            + #"<w:p><w:pPr><w:pStyle w:val="Titre1"/><w:outlineLvl w:val="9"/></w:pPr><w:r><w:t>Body text</w:t></w:r></w:p>"#
        #expect(try Self.blocks(body, styles: styles) == [
            TextBlock("Introduction", headingLevel: 1),
            TextBlock("First paragraph."),
            TextBlock("Details", headingLevel: 2),
            TextBlock("Named", headingLevel: 3),
            TextBlock("Direct", headingLevel: 2),
            TextBlock("Body text"),
        ])
    }

    @Test func titleStyleTitlesTheDocument() throws {
        let parts = DOCXTextExtractor.DOCXParts(
            document: Self.document(Self.p("The Report", style: "Title") + Self.p("Text.")),
            styles: Self.part("styles", Self.style("Title", name: "Title"))
        )
        let read = try DOCXTextExtractor.read(parts)
        #expect(read.titleStyleText == "The Report")
        #expect(read.blocks == [TextBlock("The Report", headingLevel: 1), TextBlock("Text.")])
    }

    // MARK: - Lists

    @Test func listsKeepTheirNumbersAndDropBullets() throws {
        let numbering = """
        <w:abstractNum w:abstractNumId="0">
          <w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1."/></w:lvl>
          <w:lvl w:ilvl="1"><w:start w:val="1"/><w:numFmt w:val="lowerLetter"/><w:lvlText w:val="%2)"/></w:lvl>
        </w:abstractNum>
        <w:abstractNum w:abstractNumId="1">
          <w:lvl w:ilvl="0"><w:numFmt w:val="bullet"/><w:lvlText w:val="\u{2022}"/></w:lvl>
        </w:abstractNum>
        <w:abstractNum w:abstractNumId="2">
          <w:lvl w:ilvl="0"><w:start w:val="1"/><w:numFmt w:val="upperRoman"/><w:lvlText w:val="%1."/></w:lvl>
          <w:lvl w:ilvl="1"><w:start w:val="1"/><w:numFmt w:val="decimal"/><w:lvlText w:val="%1.%2"/><w:isLgl/></w:lvl>
        </w:abstractNum>
        <w:num w:numId="1"><w:abstractNumId w:val="0"/></w:num>
        <w:num w:numId="2"><w:abstractNumId w:val="1"/></w:num>
        <w:num w:numId="3"><w:abstractNumId w:val="0"/><w:lvlOverride w:ilvl="0"><w:startOverride w:val="5"/></w:lvlOverride></w:num>
        <w:num w:numId="4"><w:abstractNumId w:val="2"/></w:num>
        """
        let body = [
            Self.p("Apples", list: (1, 0)), Self.p("Red", list: (1, 1)), Self.p("Green", list: (1, 1)),
            Self.p("Pears", list: (1, 0)), Self.p("Ripe", list: (1, 1)),
            Self.p("Bullet", list: (2, 0)),
            Self.p("Restarted", list: (3, 0)),
            Self.p("Part", list: (4, 0)), Self.p("Legal", list: (4, 1)),
        ].joined()
        #expect(try Self.blocks(body, numbering: numbering).map(\.text) == [
            "1. Apples", "a) Red", "b) Green", "2. Pears", "a) Ripe", "Bullet", "5. Restarted", "I. Part", "1.1 Legal",
        ])
    }

    @Test func numberFormats() {
        #expect(DOCXListCounter.format(28, as: "lowerLetter") == "bb")
        #expect(DOCXListCounter.format(3, as: "upperLetter") == "C")
        #expect(DOCXListCounter.format(14, as: "upperRoman") == "XIV")
        #expect(DOCXListCounter.format(9, as: "lowerRoman") == "ix")
        #expect(DOCXListCounter.format(7, as: "decimalZero") == "07")
        #expect(DOCXListCounter.format(22, as: "ordinal") == "22nd")
        #expect(DOCXListCounter.format(13, as: "ordinal") == "13th")
        #expect(DOCXListCounter.format(4, as: "chineseCounting") == "4")
    }

    // MARK: - Tables

    @Test func tableCellsEndAsCells() throws {
        let body = """
        <w:tbl><w:tr>
        <w:tc><w:p><w:r><w:t>Name</w:t></w:r></w:p></w:tc>
        <w:tc><w:p><w:r><w:t>Age</w:t></w:r></w:p></w:tc>
        </w:tr><w:tr>
        <w:tc><w:p><w:r><w:t>Ada</w:t></w:r></w:p><w:p><w:r><w:t>Lovelace</w:t></w:r></w:p></w:tc>
        <w:tc><w:p/></w:tc>
        </w:tr></w:tbl>
        """ + Self.p("After.")
        #expect(try Self.blocks(body) == [
            TextBlock("Name", isTableCell: true, startsTable: true),
            TextBlock("Age", isTableCell: true),
            TextBlock("Ada", isInTable: true),
            TextBlock("Lovelace", isTableCell: true),
            TextBlock("After."),
        ])
        let result = try StructuredText.assemble(try Self.blocks(body))
        #expect(result.words == ["Name", "Age", "Ada", "Lovelace", "After."])
        #expect(result.blockEnds.kind(at: 0) == .cell)
        #expect(result.blockEnds.kind(at: 1) == .cell)
        #expect(result.blockEnds.kind(at: 2) == .block)
        #expect(result.blockEnds.kind(at: 3) == .block)
        #expect(result.blockEnds.kind(at: 4) == .block)
    }

    // MARK: - Revisions, fields, and runs

    @Test func trackedChangesReadAsAccepted() throws {
        let body = """
        <w:p><w:r><w:t xml:space="preserve">Keep </w:t></w:r>\
        <w:del w:id="1" w:author="A"><w:r><w:delText xml:space="preserve">gone </w:delText></w:r></w:del>\
        <w:ins w:id="2" w:author="A"><w:r><w:t>added</w:t></w:r></w:ins>\
        <w:moveFrom w:id="3" w:author="A"><w:r><w:t>moved</w:t></w:r></w:moveFrom></w:p>\
        <w:p><w:pPr><w:rPr><w:del w:id="4" w:author="A"/></w:rPr></w:pPr><w:r><w:t>Joined</w:t></w:r></w:p>\
        <w:p><w:r><w:t>paragraph.</w:t></w:r></w:p>\
        <w:p><w:pPr><w:pStyle w:val="Heading1"/><w:pPrChange w:id="5" w:author="A"><w:pPr><w:pStyle w:val="Normal"/>\
        <w:outlineLvl w:val="9"/></w:pPr></w:pPrChange></w:pPr><w:r><w:t>Now a heading</w:t></w:r></w:p>
        """
        let styles = Self.style("Heading1", name: "heading 1") + Self.style("Normal", name: "Normal")
        #expect(try Self.blocks(body, styles: styles) == [
            TextBlock("Keep added"),
            TextBlock("Joined paragraph."),
            TextBlock("Now a heading", headingLevel: 1),
        ])
    }

    @Test func fieldsReadAsTheirResults() throws {
        let body = """
        <w:p><w:r><w:fldChar w:fldCharType="begin"/></w:r><w:r><w:instrText xml:space="preserve"> TOC \\o "1-3" </w:instrText></w:r>\
        <w:r><w:fldChar w:fldCharType="separate"/></w:r><w:r><w:t>Chapter One 1</w:t></w:r></w:p>\
        <w:p><w:r><w:t>Chapter Two 5</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r></w:p>\
        <w:p><w:r><w:t xml:space="preserve">See </w:t></w:r><w:r><w:fldChar w:fldCharType="begin"/></w:r>\
        <w:r><w:instrText xml:space="preserve"> REF _Ref1 \\h </w:instrText></w:r><w:r><w:fldChar w:fldCharType="separate"/></w:r>\
        <w:r><w:t>Table 2</w:t></w:r><w:r><w:fldChar w:fldCharType="end"/></w:r><w:r><w:t xml:space="preserve"> and </w:t></w:r>\
        <w:fldSimple w:instr=" DATE "><w:r><w:t>today</w:t></w:r></w:fldSimple>\
        <w:fldSimple w:instr=" PAGE "><w:r><w:t>4</w:t></w:r></w:fldSimple><w:r><w:t>.</w:t></w:r></w:p>
        """
        #expect(try Self.blocks(body) == [TextBlock("See Table 2 and today.")])
    }

    @Test func runContentReadsAsText() throws {
        let body = """
        <w:p><w:pPr><w:tabs><w:tab w:val="left" w:pos="720"/></w:tabs></w:pPr>\
        <w:r><w:t xml:space="preserve">Shown </w:t></w:r><w:r><w:rPr><w:vanish/></w:rPr><w:t xml:space="preserve">secret </w:t></w:r>\
        <w:r><w:t>text</w:t><w:tab/><w:t>after</w:t><w:br w:type="page"/><w:t>tab</w:t><w:noBreakHyphen/><w:t xml:space="preserve">free </w:t>\
        <w:sym w:font="Symbol" w:char="F061"/><w:sym w:font="Wingdings" w:char="F0FC"/></w:r></w:p>
        """
        #expect(try Self.blocks(body) == [TextBlock("Shown text after tab\u{2011}free \u{03B1}")])
    }

    @Test func textBoxesReadOnceAfterTheirParagraph() throws {
        let box = #"<w:txbxContent><w:p><w:r><w:t>Boxed words.</w:t></w:r></w:p></w:txbxContent>"#
        let body = """
        <w:p><w:r><w:t>Anchor text.</w:t></w:r><w:r><mc:AlternateContent>\
        <mc:Choice Requires="wps"><w:drawing><wp:anchor><a:graphic><a:graphicData><wps:wsp><wps:txbx>\(box)</wps:txbx>\
        </wps:wsp></a:graphicData></a:graphic></wp:anchor></w:drawing></mc:Choice>\
        <mc:Fallback><w:pict><v:shape><v:textbox>\(box)</v:textbox></v:shape></w:pict></mc:Fallback>\
        </mc:AlternateContent></w:r><w:r><w:t xml:space="preserve"> More.</w:t></w:r></w:p>
        """ + Self.p("Next.")
        #expect(try Self.blocks(body).map(\.text) == ["Anchor text. More.", "Boxed words.", "Next."])
    }

    @Test func hiddenPlaceholdersAndTablesOfContentsInContentControlsArentRead() throws {
        let body = """
        <w:sdt><w:sdtPr><w:docPartObj><w:docPartGallery w:val="Table of Contents"/></w:docPartObj></w:sdtPr>\
        <w:sdtContent>\(Self.p("Contents 1"))</w:sdtContent></w:sdt>\
        <w:sdt><w:sdtPr><w:showingPlcHdr/></w:sdtPr><w:sdtContent>\(Self.p("Click or tap here to enter text."))</w:sdtContent></w:sdt>\
        <w:sdt><w:sdtPr><w:alias w:val="Field"/></w:sdtPr><w:sdtContent>\(Self.p("Filled in."))</w:sdtContent></w:sdt>
        """
        #expect(try Self.blocks(body).map(\.text) == ["Filled in."])
    }

    @Test func mathReadsAsItsText() throws {
        let body = #"<w:p><w:r><w:t xml:space="preserve">So </w:t></w:r><m:oMath><m:r><m:t>x=2</m:t></m:r></m:oMath><w:r><w:t xml:space="preserve"> holds.</w:t></w:r></w:p>"#
        #expect(try Self.blocks(body).map(\.text) == ["So x=2 holds."])
    }

    // MARK: - Notes

    @Test func notesReadAtTheEndInTheOrderTheyreCited() throws {
        let body = """
        <w:p><w:r><w:t>Claim</w:t></w:r><w:r><w:footnoteReference w:id="2"/></w:r>\
        <w:r><w:t xml:space="preserve"> and more</w:t></w:r><w:r><w:endnoteReference w:id="1"/></w:r><w:r><w:t>.</w:t></w:r></w:p>\
        <w:p><w:r><w:t>Again</w:t></w:r><w:r><w:footnoteReference w:id="1"/></w:r><w:r><w:footnoteReference w:id="2"/></w:r></w:p>
        """
        let footnotes = """
        <w:footnote w:type="separator" w:id="-1"><w:p><w:r><w:separator/></w:r></w:p></w:footnote>\
        <w:footnote w:type="continuationSeparator" w:id="0"><w:p><w:r><w:t>continued</w:t></w:r></w:p></w:footnote>\
        <w:footnote w:id="1"><w:p><w:r><w:footnoteRef/></w:r><w:r><w:t xml:space="preserve"> First note.</w:t></w:r></w:p></w:footnote>\
        <w:footnote w:id="2"><w:p><w:r><w:footnoteRef/></w:r><w:r><w:t>Second note.</w:t></w:r></w:p></w:footnote>
        """
        let endnotes = #"<w:endnote w:id="1"><w:p><w:r><w:endnoteRef/></w:r><w:r><w:t>End note.</w:t></w:r></w:p></w:endnote>"#
        #expect(try Self.blocks(body, footnotes: footnotes, endnotes: endnotes).map(\.text) == [
            "Claim and more.", "Again", "Second note.", "First note.", "End note.",
        ])
    }

    // MARK: - Packages

    @Test func relationshipTargetsResolveInsideThePackage() {
        #expect(DOCXPackage.resolve("../media/x.png", relativeTo: "word") == "media/x.png")
        #expect(DOCXPackage.resolve("/word/document.xml", relativeTo: "") == "word/document.xml")
        #expect(DOCXPackage.resolve("styles.xml", relativeTo: "word") == "word/styles.xml")
        #expect(DOCXPackage.resolve("../../etc/passwd", relativeTo: "word") == nil)
    }

    @Test func importsAWordDocument() throws {
        let relationships = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
        let entries: [(String, Data)] = [
            ("[Content_Types].xml", Data("<Types/>".utf8)),
            ("_rels/.rels", Data("""
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
            <Relationship Id="rId1" Type="\(relationships)/officeDocument" Target="word/main.xml"/>\
            <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/package/2006/relationships/metadata/core-properties" Target="docProps/core.xml"/>\
            </Relationships>
            """.utf8)),
            ("word/_rels/main.xml.rels", Data("""
            <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
            <Relationship Id="rId1" Type="\(relationships)/styles" Target="styles.xml"/>\
            <Relationship Id="rId2" Type="\(relationships)/hyperlink" Target="https://example.com" TargetMode="External"/>\
            </Relationships>
            """.utf8)),
            ("word/main.xml", Self.document(
                Self.p("Overview", style: "Heading1") + Self.p("It works 2000") + Self.p("BCE well.")
                    + Self.p("Next part", style: "Heading1") + Self.p("More text.")
            )),
            ("word/styles.xml", Self.part("styles", Self.style("Heading1", name: "heading 1", outlineLevel: 0))),
            ("docProps/core.xml", Data("""
            <cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties" \
            xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title> The  Plan </dc:title><dc:creator>Someone</dc:creator></cp:coreProperties>
            """.utf8)),
        ]
        let url = FileManager.default.temporaryDirectory.appending(path: "word-\(UUID().uuidString).docx")
        try Self.storedZIP(entries).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let result = try DocumentImportPipeline.extractWordsAndChapters(from: url)
        #expect(result.sourceType == .docx)
        #expect(result.title == "The Plan")
        #expect(result.author == "Someone")
        #expect(result.words == ["Overview", "It", "works", "2000", "BCE", "well.", "Next", "part", "More", "text."])
        #expect(result.chapters == [Chapter(title: "Overview", wordIndex: 0), Chapter(title: "Next part", wordIndex: 6)])
        #expect(result.complexityScores.count == result.words.count)
        // A number unit never joins across paragraphs.
        #expect(result.blockEnds.kind(at: 0) == .block)
        #expect(result.blockEnds.kind(at: 3) == .block)
        #expect(result.blockEnds.kind(at: 5) == .block)
        #expect(result.blockEnds.kind(at: 9) == .block)
    }

    @Test func aDocumentWithoutAMainPartFails() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "empty-\(UUID().uuidString).docx")
        try Self.storedZIP([("readme.txt", Data("hello".utf8))]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: DocumentImportError.wordExtractionFailed) {
            try DocumentImportPipeline.extractWordsAndChapters(from: url)
        }
    }

    @Test(arguments: [
        ("EncryptedPackage", DocumentImportError.wordPasswordProtected),
        ("WordDocument", DocumentImportError.wordLegacyFormat),
        ("Workbook", DocumentImportError.wordExtractionFailed),
    ])
    func compoundFilesAreProtectedOrOlderDocuments(_ stream: String, _ error: DocumentImportError) throws {
        var data = Data([0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]) + Data(count: 504)
        data += Data(stream.utf16.flatMap { [UInt8($0 & 0xFF), UInt8($0 >> 8)] })
        let url = FileManager.default.temporaryDirectory.appending(path: "locked-\(UUID().uuidString).docx")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: error) {
            try DocumentImportPipeline.extractWordsAndChapters(from: url)
        }
    }

    @Test func notAWordDocumentFails() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "text-\(UUID().uuidString).docx")
        try Data("Just some text.".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        #expect(throws: DocumentImportError.wordExtractionFailed) {
            try DocumentImportPipeline.extractWordsAndChapters(from: url)
        }
    }

    @Test func cancellationStopsReading() async {
        let task = Task<Void, Error> {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try DOCXTextExtractor.read(DOCXTextExtractor.DOCXParts(document: Self.document(Self.p("Text."))))
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    /// A ZIP of stored entries, which `ZIPExtractor` reads without
    /// checking CRCs.
    private static func storedZIP(_ entries: [(String, Data)]) -> Data {
        func le16(_ value: Int) -> Data { withUnsafeBytes(of: UInt16(value).littleEndian) { Data($0) } }
        func le32(_ value: Int) -> Data { withUnsafeBytes(of: UInt32(value).littleEndian) { Data($0) } }
        var zip = Data()
        var central = Data()
        for (name, content) in entries {
            let nameData = Data(name.utf8)
            let offset = zip.count
            zip += le32(0x04034b50) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0)
            zip += le32(content.count) + le32(content.count) + le16(nameData.count) + le16(0) + nameData + content
            central += le32(0x02014b50) + le16(20) + le16(20) + le16(0) + le16(0) + le16(0) + le16(0) + le32(0)
            central += le32(content.count) + le32(content.count) + le16(nameData.count) + le16(0) + le16(0)
            central += le16(0) + le16(0) + le32(0) + le32(offset) + nameData
        }
        let centralOffset = zip.count
        zip += central
        zip += le32(0x06054b50) + le16(0) + le16(0) + le16(entries.count) + le16(entries.count)
        zip += le32(central.count) + le32(centralOffset) + le16(0)
        return zip
    }
}
