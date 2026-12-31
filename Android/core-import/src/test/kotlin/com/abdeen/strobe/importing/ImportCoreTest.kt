package com.abdeen.strobe.importing

import com.abdeen.strobe.engine.TextCleaningLevel
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ImportCoreTest {
    @Test
    fun decodesUtf8BomAndStripsGutenbergBoilerplate() {
        val raw = byteArrayOf(0xEF.toByte(), 0xBB.toByte(), 0xBF.toByte()) + "Hello".toByteArray()
        assertEquals("Hello", TextDecoding.decode(raw))

        val book = "Project Gutenberg header\n*** START OF THE PROJECT GUTENBERG EBOOK DEMO ***\nBody words.\n*** END OF THE PROJECT GUTENBERG EBOOK DEMO ***\nProject Gutenberg footer"
        assertEquals("Body words.", GutenbergBoilerplate.strip(book))
    }

    @Test
    fun authorNamesNormalizesSortFormsAndDropsSoftware() {
        assertEquals("Jane Austen", AuthorNames.clean(listOf("Austen, Jane")))
        assertNull(AuthorNames.clean(listOf("calibre 7.0")))
        assertNull(AuthorNames.clean(listOf("Unknown")))
        assertEquals("Ada Lovelace", AuthorNames.webByline("By Ada Lovelace"))
    }

    @Test
    fun markdownExtractsFrontMatterHeadingChaptersAndSkipsCode() {
        val md = """
            ---
            title: Sample Note
            author: Jane Austen
            ---
            # Chapter One
            See [[Target|displayed text]] and skip code:
            ```kotlin
            val hidden = 42
            ```
            Final sentence.
        """.trimIndent()
        val res = MarkdownTextExtractor.extract(md)
        assertEquals("Sample Note", res.title)
        assertEquals("Jane Austen", res.author)
        assertEquals(1, res.chapters.size)
        assertTrue(res.words.contains("displayed"))
        assertTrue(!res.words.contains("hidden"))
        assertTrue(!res.blockEnds.isEmpty)
    }

    @Test
    fun textCleanerRemovesRepeatedHeadersAndPageNumbers() {
        val pages = List(5) { i ->
            "My Book Title\nParagraph line $i here.\n${i + 1}\nFooter Note"
        }
        val cleaned = TextCleaner.cleanPages(pages, TextCleaningLevel.STANDARD)
        assertTrue(cleaned.all { !it.contains("My Book Title") && !it.contains("Footer Note") })
    }
}
