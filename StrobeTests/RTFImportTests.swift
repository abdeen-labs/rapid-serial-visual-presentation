import Foundation
import Testing
internal import UniformTypeIdentifiers
@testable import Strobe

struct RTFImportTests {

    private static func read(_ rtf: String) throws -> (blocks: [TextBlock], title: String?, author: String?) {
        try RTFTextExtractor.read(Data(rtf.utf8))
    }

    // MARK: - Detection

    @Test func detectsRichText() {
        #expect(DocumentImportPipeline.resolveSourceType(for: URL(fileURLWithPath: "/tmp/notes.rtf")) == .rtf)
        #expect(DocumentImportPipeline.resolveSourceType(for: URL(fileURLWithPath: "/tmp/Notes.RTFD")) == .rtf)
        #expect(DocumentImportPipeline.resolveSourceType(for: URL(fileURLWithPath: "/tmp/notes"), detectedContentType: .rtf) == .rtf)
        #expect(DocumentImportPipeline.resolveSourceType(for: URL(fileURLWithPath: "/tmp/notes"), detectedContentType: .rtfd) == .rtf)
        #expect(DocumentImportPipeline.supportedContentTypes.contains(.rtf))
        #expect(DocumentImportPipeline.supportedContentTypes.contains(.rtfd))
        #expect(DocumentImportPipeline.resolveTitle(metadataTitle: nil, fileName: "meeting_notes.rtf") == "Meeting Notes")
    }

    @Test func richTextIsLabeledRTF() {
        #expect(DocumentKind(fileName: "Notes.rtf") == .richText)
        #expect(DocumentKind(fileName: "Notes.rtfd") == .richText)
        #expect(DocumentKind.richText.label == "RTF")
    }

    // MARK: - Structure

    @Test func headingsComeFromOutlineLevelsAndStyles() throws {
        let rtf = #"""
        {\rtf1\ansi\ansicpg1252\deff0
        {\fonttbl{\f0\froman\fcharset0 Times New Roman;}}
        {\colortbl;\red255\green0\blue0;}
        {\stylesheet{\s0 Normal;}{\s1\outlinelevel0 Titre 1;}{\s2 heading 2;}{\*\cs10 Default Paragraph Font;}}
        {\info{\title The Plan}{\author Someone}}
        \pard\plain\s1\outlinelevel0 Introduction\par
        \pard\plain First paragraph with \b bold\b0  text.\par
        \pard\plain\s2 Details\par
        \pard\plain\outlinelevel1 Direct\par
        \pard\plain\s1\outlinelevel9 Body text\par
        \pard\plain Caf\'e9 na\u239\'efve \u8220?quoted\u8221?\par
        }
        """#
        let read = try Self.read(rtf)
        #expect(read.title == "The Plan")
        #expect(read.author == "Someone")
        #expect(read.blocks == [
            TextBlock("Introduction", headingLevel: 1),
            TextBlock("First paragraph with bold text."),
            TextBlock("Details", headingLevel: 2),
            TextBlock("Direct", headingLevel: 2),
            TextBlock("Body text"),
            TextBlock("Caf\u{E9} na\u{EF}ve \u{201C}quoted\u{201D}"),
        ])
    }

    @Test func listsAndTables() throws {
        let rtf = #"""
        {\rtf1\ansi
        \pard{\listtext 1.\tab}First item\par
        \pard{\listtext \u8226?\tab}Bullet item\par
        \trowd\cellx1000\cellx2000
        \pard\intbl Name\cell Age\cell\row
        \trowd\cellx1000\cellx2000
        \pard\intbl Ada\par Lovelace\cell \cell\row
        \pard After.\par
        }
        """#
        #expect(try Self.read(rtf).blocks == [
            TextBlock("1. First item"),
            TextBlock("Bullet item"),
            TextBlock("Name", isTableCell: true, startsTable: true),
            TextBlock("Age", isTableCell: true),
            TextBlock("Ada", isInTable: true),
            TextBlock("Lovelace", isTableCell: true),
            TextBlock("After."),
        ])
    }

    @Test func fieldsRevisionsHiddenTextAndNotes() throws {
        let rtf = #"""
        {\rtf1\ansi
        {\field{\*\fldinst {TOC \\o "1-3" }}{\fldrslt {Contents 1\par More 2\par}}}
        \pard See {\field{\*\fldinst {HYPERLINK "https://example.com"}}{\fldrslt {\ul the site}}} now.\par
        \pard Shown {\v secret }text{\deleted  gone} here.\par
        \pard Joined{\deleted\par} paragraph.\par
        \pard Claim{\super\chftn{\footnote\pard\plain{\super\chftn} First note.\par}} and{\super\chftn{\footnote\ftnalt\pard\plain End note.}} more.\par
        {\header\pard Running head\par}
        {\*\annotation Remember this.}
        }
        """#
        #expect(try Self.read(rtf).blocks.map(\.text) == [
            "See the site now.", "Shown text here.", "Joined paragraph.", "Claim and more.", "First note.", "End note.",
        ])
    }

    // MARK: - Characters

    @Test func codePagesAndSymbolFonts() throws {
        let rtf = #"""
        {\rtf1\ansi\ansicpg1252
        {\fonttbl{\f0\fnil\fcharset0 Helvetica;}{\f1\fnil\fcharset204 Arial;}{\f2\fnil\fcharset2 Symbol;}{\f3\fnil\fcharset2 Wingdings;}}
        \f1 \'cf\'f0\'e8\'e2\'e5\'f2\f0  and {\f2 a+b} {\f3 J}\par
        Smile \u-10179?\u-8704?\par
        Line one\line line two\tab end\emdash done\par
        }
        """#
        #expect(try Self.read(rtf).blocks.map(\.text) == [
            "\u{41F}\u{440}\u{438}\u{432}\u{435}\u{442} and \u{3B1}+\u{3B2}",
            "Smile \u{1F600}",
            "Line one line two end\u{2014}done",
        ])
    }

    @Test func attachmentsArentRead() throws {
        let rtf = #"""
        {\rtf1\ansi\ansicpg1252
        Before {{\NeXTGraphic pic.png \width100 \height100}\'ac} after.\par
        And {{\NeXTGraphic pic.png \width100 \height100 \appleattachmentpadding0}\uc0\u65532 } then.\par
        {\pict\pngblip 89504e470d0a1a0a}Done.\par
        }
        """#
        #expect(try Self.read(rtf).blocks.map(\.text) == ["Before after.", "And then.", "Done."])
    }

    @Test func notRichTextFails() {
        #expect(throws: DocumentImportError.noReadableText) {
            try RTFTextExtractor.read(Data("Plain words.".utf8))
        }
    }

    @Test func cancellationStopsReading() async {
        let task = Task<Void, Error> {
            withUnsafeCurrentTask { $0?.cancel() }
            _ = try RTFTextExtractor.read(Data(#"{\rtf1 Text.\par}"#.utf8))
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    // MARK: - Import pipeline

    @Test func importsARichTextFile() throws {
        let rtf = #"""
        {\rtf1\ansi{\stylesheet{\s1 heading 1;}}{\info{\title  Field  Notes }}
        \pard\s1 Overview\par
        \pard It works 2000\par
        \pard BCE well.\par
        }
        """#
        let url = FileManager.default.temporaryDirectory.appending(path: "notes-\(UUID().uuidString).rtf")
        try Data(rtf.utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let result = try DocumentImportPipeline.extractWordsAndChapters(from: url)
        #expect(result.sourceType == .rtf)
        #expect(result.title == "Field Notes")
        #expect(result.words == ["Overview", "It", "works", "2000", "BCE", "well."])
        #expect(result.chapters == [Chapter(title: "Overview", wordIndex: 0)])
        #expect(result.complexityScores.count == result.words.count)
        #expect(result.blockEnds.kind(at: 0) == .block)
        #expect(result.blockEnds.kind(at: 3) == .block)
        #expect(result.blockEnds.kind(at: 5) == .block)
    }

    @Test func importsARichTextPackage() throws {
        let package = FileManager.default.temporaryDirectory.appending(path: "notes-\(UUID().uuidString).rtfd")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: package) }
        try Data(#"{\rtf1\ansi Inside the package.\par}"#.utf8).write(to: package.appending(path: "TXT.rtf"))

        let result = try DocumentImportPipeline.extractWordsAndChapters(from: package)
        #expect(result.sourceType == .rtf)
        #expect(result.words == ["Inside", "the", "package."])
        #expect(result.title == nil)
    }
}
