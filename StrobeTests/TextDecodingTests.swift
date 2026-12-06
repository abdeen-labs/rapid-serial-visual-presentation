import Foundation
import Testing
@testable import Strobe

struct TextDecodingTests {

    private func encoded(_ text: String, _ encoding: String.Encoding) throws -> Data {
        try #require(text.data(using: encoding, allowLossyConversion: false))
    }

    // MARK: - Unicode

    @Test func validUTF8StaysAsIs() {
        let text = "Plain text, café, 漢字, مرحبا, and 🙂."
        let result = TextDecoding.decoded(Data(text.utf8))
        #expect(result.text == text)
        #expect(result.encoding == .utf8)
    }

    @Test func emptyDataIsEmptyText() {
        #expect(TextDecoding.decode(Data()) == "")
    }

    @Test func utf8ByteOrderMarkIsDropped() {
        let data = Data([0xEF, 0xBB, 0xBF]) + Data("Chapter one".utf8)
        #expect(TextDecoding.decode(data) == "Chapter one")
    }

    @Test func utf16WithByteOrderMarks() throws {
        let text = "Notepad saved this: café “quoted” 日本語."
        let littleEndian = Data([0xFF, 0xFE]) + (try encoded(text, .utf16LittleEndian))
        let bigEndian = Data([0xFE, 0xFF]) + (try encoded(text, .utf16BigEndian))
        #expect(TextDecoding.decoded(littleEndian) == .init(text: text, encoding: .utf16LittleEndian))
        #expect(TextDecoding.decoded(bigEndian) == .init(text: text, encoding: .utf16BigEndian))
    }

    @Test func utf32WithByteOrderMark() throws {
        let text = "Wide text, naïve."
        let data = Data([0xFF, 0xFE, 0x00, 0x00]) + (try encoded(text, .utf32LittleEndian))
        #expect(TextDecoding.decoded(data) == .init(text: text, encoding: .utf32LittleEndian))
    }

    @Test func utf16WithoutByteOrderMark() throws {
        let text = "Hello from an old export. It has no byte order mark, but it's café text."
        #expect(TextDecoding.decoded(try encoded(text, .utf16LittleEndian)).text == text)
        #expect(TextDecoding.decoded(try encoded(text, .utf16BigEndian)).text == text)
    }

    @Test func mostlyUTF8WithAStrayByteStaysUTF8() {
        var data = Data(String(repeating: "naïve café résumé déjà ", count: 10).utf8)
        data.append(0xFF)
        let result = TextDecoding.decoded(data)
        #expect(result.encoding == .utf8)
        #expect(result.text == String(decoding: data, as: UTF8.self))
    }

    // MARK: - Latin

    @Test func readsWindows1252() throws {
        let text = "Café “déjà vu” — naïve façade, Straße. It’s fine…"
        let result = TextDecoding.decoded(try encoded(text, .windowsCP1252))
        #expect(result == .init(text: text, encoding: .windowsCP1252))
    }

    @Test func latin1ReadsAsWindows1252() throws {
        let text = "Ça coûte très cher à Noël."
        #expect(TextDecoding.decode(try encoded(text, .isoLatin1)) == text)
    }

    @Test func readsMacRoman() throws {
        let text = "Le café était très “bon” — à l’époque."
        let result = TextDecoding.decoded(try encoded(text, .macOSRoman))
        #expect(result == .init(text: text, encoding: .macOSRoman))
    }

    /// Cyrillic read as Windows-1252 is runs of accented letters: unsure, so
    /// it reads as before.
    @Test func unconvincingGuessFallsBackToLossyUTF8() throws {
        let data = try encoded("Привет, как дела? Это проверка текста.", .windowsCP1251)
        let result = TextDecoding.decoded(data)
        #expect(result.encoding == .utf8)
        #expect(result.text == String(decoding: data, as: UTF8.self))
    }

    // MARK: - CJK

    private let japanese = "吾輩は猫である。名前はまだ無い。どこで生れたかとんと見当がつかぬ。何でも薄暗いじめじめした所でニャーニャー泣いていた事だけは記憶している。"
    private let simplifiedChinese = "我们今天在学校里学习了很多新的知识，老师说这些内容对我们将来的工作和生活都非常重要。"
    private let traditionalChinese = "我們今天在學校裡學習了很多新的知識，老師說這些內容對我們將來的工作和生活都非常重要。"
    private let korean = "우리는 오늘 학교에서 많은 것을 배웠습니다. 선생님은 이 내용이 우리의 미래에 매우 중요하다고 말씀하셨습니다."

    @Test func readsShiftJIS() throws {
        let result = TextDecoding.decoded(try encoded(japanese, TextDecoding.shiftJIS))
        #expect(result == .init(text: japanese, encoding: TextDecoding.shiftJIS))
    }

    @Test func readsEUCJP() throws {
        let result = TextDecoding.decoded(try encoded(japanese, .japaneseEUC))
        #expect(result == .init(text: japanese, encoding: .japaneseEUC))
    }

    @Test func readsGB18030() throws {
        let result = TextDecoding.decoded(try encoded(simplifiedChinese, TextDecoding.gb18030))
        #expect(result == .init(text: simplifiedChinese, encoding: TextDecoding.gb18030))
    }

    @Test func readsBig5() throws {
        let result = TextDecoding.decoded(try encoded(traditionalChinese, TextDecoding.big5))
        #expect(result == .init(text: traditionalChinese, encoding: TextDecoding.big5))
    }

    @Test func readsKorean() throws {
        let result = TextDecoding.decoded(try encoded(korean, TextDecoding.korean))
        #expect(result == .init(text: korean, encoding: TextDecoding.korean))
    }

    @Test func cjkWithEnglishAroundIt() throws {
        let text = "Notes (2019)\n\n" + japanese + "\n\nThe end."
        #expect(TextDecoding.decode(try encoded(text, TextDecoding.shiftJIS)) == text)
    }

    // MARK: - Arabic

    @Test func readsWindows1256() throws {
        let text = "هذا كتاب جميل، قرأته في يوم واحد."
        let result = TextDecoding.decoded(try encoded(text, TextDecoding.windowsArabic))
        #expect(result == .init(text: text, encoding: TextDecoding.windowsArabic))
    }

    @Test func readsISO8859_6() throws {
        let text = "هذا كتاب جميل وقصير قرأته في يوم واحد"
        let result = TextDecoding.decoded(try encoded(text, TextDecoding.isoArabic))
        #expect(result == .init(text: text, encoding: TextDecoding.isoArabic))
    }

    // MARK: - Markup

    @Test func xmlDeclarationIsHonored() throws {
        let page = #"<?xml version="1.0" encoding="windows-1252"?><html><body><p>Café “quoted”</p></body></html>"#
        #expect(TextDecoding.decodeMarkup(try encoded(page, .windowsCP1252)) == page)
    }

    @Test func metaCharsetIsHonoredForShortText() throws {
        let page = #"<html><head><meta charset="Shift_JIS"/></head><body><p>日本</p></body></html>"#
        #expect(TextDecoding.decodeMarkup(try encoded(page, TextDecoding.shiftJIS)) == page)
    }

    @Test func httpEquivLatin1ReadsAsWindows1252() throws {
        let page = #"<html><head><meta http-equiv="Content-Type" content="text/html; charset=iso-8859-1"></head><body>“Hi”</body></html>"#
        #expect(TextDecoding.decodeMarkup(try encoded(page, .windowsCP1252)) == page)
    }

    /// A page saved as UTF-8 that still declares Latin-1 imports correctly
    /// today; the declaration doesn't change that.
    @Test func validUTF8BeatsAWrongDeclaration() {
        let page = #"<html><head><meta charset="iso-8859-1"></head><body>Café</body></html>"#
        #expect(TextDecoding.decodeMarkup(Data(page.utf8)) == page)
    }

    @Test func labels() {
        #expect(TextDecoding.encoding(forLabel: "UTF-8") == .utf8)
        #expect(TextDecoding.encoding(forLabel: "ISO-8859-1") == .windowsCP1252)
        #expect(TextDecoding.encoding(forLabel: "utf-16") == nil)
        #expect(TextDecoding.encoding(forLabel: "GB2312") == TextDecoding.gb18030)
        #expect(TextDecoding.encoding(forLabel: "not-a-charset") == nil)
    }

    // MARK: - Importers

    @Test func epubContentReadsItsDeclaredEncoding() throws {
        let page = #"<?xml version="1.0" encoding="iso-8859-1"?><html><body><p>Déjà vu.</p></body></html>"#
        let content = EPUBContent.parse(try encoded(page, .isoLatin1))
        #expect(content.text.contains("Déjà vu."))
    }

    @Test func plainTextFileImportsInItsEncoding() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        try encoded("Le café était très “bon”.", .windowsCP1252).write(to: url)

        let result = try DocumentImportPipeline.extractWordsAndChapters(from: url, cleaningLevel: .none)
        #expect(result.words == ["Le", "café", "était", "très", "“bon”."])
    }
}
