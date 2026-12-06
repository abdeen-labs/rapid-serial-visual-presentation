import Foundation
import PDFKit
import Testing
@testable import Strobe

/// The author line: joining names, cleaning one, putting a sort form in
/// reading order, and what PDFs, web bylines, and the person give.
struct AuthorNamesTests {

    // MARK: - Joining

    @Test func joinsNamesAsALine() {
        #expect(AuthorNames.joined([]) == nil)
        #expect(AuthorNames.joined(["Jane Austen"]) == "Jane Austen")
        #expect(AuthorNames.joined(["Neil Gaiman", "Terry Pratchett"]) == "Neil Gaiman and Terry Pratchett")
        #expect(AuthorNames.joined(["A. Lovelace", "C. Babbage", "M. Somerville"])
            == "A. Lovelace, C. Babbage, and M. Somerville")
    }

    @Test func sumsUpNamesPastThree() {
        #expect(AuthorNames.joined(["Ann Lee", "Bo Diaz", "Cy Ng", "Di Roe", "Ed Fox"])
            == "Ann Lee, Bo Diaz, Cy Ng, and others")
    }

    @Test func joinsArabicNamesWithWaw() {
        #expect(AuthorNames.joined(["نجيب محفوظ"]) == "نجيب محفوظ")
        #expect(AuthorNames.joined(["طه حسين", "توفيق الحكيم"]) == "طه حسين وتوفيق الحكيم")
        #expect(AuthorNames.joined(["علي", "عمر", "سعد", "زيد"]) == "علي وعمر وسعد وآخرون")
        // Mixed scripts read as English.
        #expect(AuthorNames.joined(["طه حسين", "Jane Doe"]) == "طه حسين and Jane Doe")
    }

    @Test func bylineDropsRepeatsAndJunk() {
        #expect(AuthorNames.byline(["Jane Austen", "jane austen", "Unknown"]) == "Jane Austen")
        #expect(AuthorNames.byline(["Ann Lee; Bo Diaz"]) == "Ann Lee and Bo Diaz")
        #expect(AuthorNames.byline(["", "  ", "Unknown Author"]) == nil)
        #expect(AuthorNames.byline(["Émile Zola", "Emile Zola"]) == "Émile Zola")
    }

    // MARK: - One name

    @Test func cleansWhitespaceQuotesAndBy() {
        #expect(AuthorNames.cleaned("  Jane \n  Austen ") == "Jane Austen")
        #expect(AuthorNames.cleaned("\u{201C}Jane Austen\u{201D}") == "Jane Austen")
        #expect(AuthorNames.cleaned("By Jane Austen") == "Jane Austen")
        #expect(AuthorNames.cleaned("by: Jane Austen") == "Jane Austen")
        #expect(AuthorNames.cleaned("Written by Jane Austen,") == "Jane Austen")
        #expect(AuthorNames.cleaned("Author: Jane Austen") == "Jane Austen")
        #expect(AuthorNames.cleaned("بقلم نجيب محفوظ") == "نجيب محفوظ")
        // A name that starts with "By" keeps it.
        #expect(AuthorNames.cleaned("Byron Katie") == "Byron Katie")
        #expect(AuthorNames.cleaned("Martin Luther King Jr.") == "Martin Luther King Jr.")
    }

    @Test(arguments: [
        "", "Unknown", "unknown author", "N/A", "null", "Author", "Various",
        "admin", "jsmith", "user123", "Windows User", "Microsoft Office User",
        "Microsoft Word - report.docx", "Adobe Acrobat Pro", "LaTeX with hyperref",
        "jane@example.com", "https://example.com/jane", "example.com", "www.example.org",
        "By Staff", "Editorial Team", "The Editors", "DOMAIN\\jsmith", "j_smith",
        "2024-03-03", "...", "مجهول",
        String(repeating: "Name ", count: 30),
    ])
    func dropsJunk(_ value: String) {
        #expect(AuthorNames.cleaned(value) == nil)
    }

    @Test(arguments: [
        "Plato", "Anonymous", "bell hooks", "J. R. R. Tolkien", "Ursula K. Le Guin",
        "Gabriel García Márquez", "Seth Grahame-Smith", "Flannery O'Connor", "نجيب محفوظ", "村上春樹",
    ])
    func keepsRealNames(_ name: String) {
        #expect(AuthorNames.cleaned(name) == name)
    }

    // MARK: - Reading order

    @Test func turnsAroundAPlainSortForm() {
        #expect(AuthorNames.readingOrder("Austen, Jane") == "Jane Austen")
        #expect(AuthorNames.readingOrder("Tolkien, J. R. R.") == "J. R. R. Tolkien")
    }

    @Test func turnsAroundALongerSortFormOnlyWhenMarked() {
        #expect(AuthorNames.readingOrder("Le Guin, Ursula K.") == "Le Guin, Ursula K.")
        #expect(AuthorNames.readingOrder("Le Guin, Ursula K.", fileAs: "Le Guin, Ursula K.") == "Ursula K. Le Guin")
    }

    @Test func leavesTwoNamesAndSuffixesAlone() {
        #expect(AuthorNames.readingOrder("Jane Austen, Seth Grahame-Smith") == "Jane Austen, Seth Grahame-Smith")
        #expect(AuthorNames.readingOrder("King, Jr.") == "King, Jr.")
        #expect(AuthorNames.readingOrder("Doe, Jane, Jr.") == "Doe, Jane, Jr.")
        #expect(AuthorNames.readingOrder("Jane Austen") == "Jane Austen")
    }

    // MARK: - PDF

    @Test func pdfAuthorPassesOverItsSoftware() {
        #expect(AuthorNames.pdfAuthor("Jane Doe", software: ["Microsoft Word", "macOS Quartz PDFContext"]) == "Jane Doe")
        #expect(AuthorNames.pdfAuthor("Pages", software: ["Pages", "macOS Version 15.0 Quartz PDFContext"]) == nil)
        #expect(AuthorNames.pdfAuthor("Smith, John; Doe, Jane") == "John Smith and Jane Doe")
        #expect(AuthorNames.pdfAuthor("  ") == nil)
        #expect(AuthorNames.pdfAuthor(nil) == nil)
        #expect(AuthorNames.pdfAuthor("owner") == nil)
    }

    @Test func pdfAttributesGiveTheAuthor() {
        #expect(PDFTextExtractor.author(in: [:]) == nil)
        let named: [AnyHashable: Any] = [
            PDFDocumentAttribute.authorAttribute: "Ada Lovelace",
            PDFDocumentAttribute.creatorAttribute: "LaTeX with hyperref",
        ]
        #expect(PDFTextExtractor.author(in: named) == "Ada Lovelace")
        let several: [AnyHashable: Any] = [PDFDocumentAttribute.authorAttribute: ["Ann Lee", "Bo Diaz"]]
        #expect(PDFTextExtractor.author(in: several) == "Ann Lee and Bo Diaz")
        let software: [AnyHashable: Any] = [
            PDFDocumentAttribute.authorAttribute: "Quill",
            PDFDocumentAttribute.producerAttribute: "Quill",
        ]
        #expect(PDFTextExtractor.author(in: software) == nil)
    }

    // MARK: - Web bylines

    @Test(arguments: [
        ("By Jane Doe", "Jane Doe"),
        ("By JANE DOE | March 3, 2024", "JANE DOE"),
        ("Jane DoeMarch 3, 2024", "Jane Doe"),
        ("Jane Doe Updated 3:45 PM EST", "Jane Doe"),
        ("Jane DoeUpdated Mar. 3, 2024", "Jane Doe"),
        ("By Jane Doe on Monday, March 3, 2024", "Jane Doe"),
        ("Jane Doe, Staff Writer", "Jane Doe"),
        ("Jane Doe • 5 min read", "Jane Doe"),
        ("Jane Doe; John Roe", "Jane Doe and John Roe"),
        ("By Jane Doe and John Roe", "Jane Doe and John Roe"),
        ("Doe, Jane", "Jane Doe"),
    ])
    func webBylineKeepsTheName(_ raw: String, _ expected: String) {
        #expect(AuthorNames.webByline(raw) == expected)
    }

    @Test(arguments: ["By Staff", "Staff Reporter", "Editorial Board Desk", "Updated March 3, 2024", "nytimes.com", ""])
    func webBylineDropsWhatNamesNoOne(_ raw: String) {
        #expect(AuthorNames.webByline(raw) == nil)
    }

    @Test func webBylineOfNothingIsNil() {
        #expect(AuthorNames.webByline(nil) == nil)
    }

    // MARK: - Typed

    @Test func editedAuthorIsKeptAsTyped() {
        #expect(AuthorNames.edited("  ") == nil)
        #expect(AuthorNames.edited(" jsmith ") == "jsmith")
        #expect(AuthorNames.edited("Neil Gaiman  and\nTerry Pratchett") == "Neil Gaiman and Terry Pratchett")
        #expect(AuthorNames.edited(String(repeating: "a", count: 500))?.count == AuthorNames.maxEditedLength)
    }

    // MARK: - Library

    @Test func searchMatchesTitleOrAuthor() {
        #expect(Document.matches("pride", title: "Pride and Prejudice", author: "Jane Austen"))
        #expect(Document.matches("austen", title: "Pride and Prejudice", author: "Jane Austen"))
        #expect(!Document.matches("bronte", title: "Pride and Prejudice", author: "Jane Austen"))
        #expect(!Document.matches("austen", title: "Pride and Prejudice", author: nil))
    }

    @Test func spokenTitleNamesTheAuthor() {
        #expect(Document.spokenTitle(title: "Emma", author: "Jane Austen") == "Emma, by Jane Austen")
        #expect(Document.spokenTitle(title: "Emma", author: nil) == "Emma")
    }
}
