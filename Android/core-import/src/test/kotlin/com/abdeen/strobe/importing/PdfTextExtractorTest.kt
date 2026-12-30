package com.abdeen.strobe.importing

import com.tom_roush.pdfbox.android.PDFBoxResourceLoader
import com.tom_roush.pdfbox.pdmodel.PDDocument
import com.tom_roush.pdfbox.pdmodel.PDPage
import com.tom_roush.pdfbox.pdmodel.PDPageContentStream
import com.tom_roush.pdfbox.pdmodel.font.PDType1Font
import com.tom_roush.pdfbox.pdmodel.interactive.documentnavigation.destination.PDPageFitDestination
import com.tom_roush.pdfbox.pdmodel.interactive.documentnavigation.outline.PDDocumentOutline
import com.tom_roush.pdfbox.pdmodel.interactive.documentnavigation.outline.PDOutlineItem
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class PdfTextExtractorTest {
    private val context = RuntimeEnvironment.getApplication()

    /** Four pages of two chapters, each page under the same running head. */
    private fun book(): File {
        PDFBoxResourceLoader.init(context)
        val file = File.createTempFile("book", ".pdf")
        PDDocument().use { pdf ->
            val outline = PDDocumentOutline().also { pdf.documentCatalog.documentOutline = it }
            for (number in 1..4) {
                val page = PDPage().also(pdf::addPage)
                PDPageContentStream(pdf, page).use { out ->
                    fun line(text: String, y: Float, size: Float = 12f) {
                        out.beginText()
                        out.setFont(PDType1Font.HELVETICA, size)
                        out.newLineAtOffset(72f, y)
                        out.showText(text)
                        out.endText()
                    }
                    line("The Quiet River Book", 740f, 9f)
                    if (number % 2 == 1) line("Chapter Heading Number ${if (number == 1) "One" else "Two"}", 680f, 24f)
                    line("On page $number the water runs slowly past the old mill and the", 640f)
                    line("wooden bridge, where ${listOf("farmers", "children", "travellers", "painters")[number - 1]} stop to look at it for a while", 625f)
                    line("before they ${listOf("walk home.", "run back.", "ride on.", "pack up.")[number - 1]}", 610f)
                }
                if (number % 2 == 1) {
                    outline.addLast(PDOutlineItem().apply {
                        title = "Chapter Heading Number ${if (number == 1) "One" else "Two"}"
                        destination = PDPageFitDestination().also { it.page = page }
                    })
                }
            }
            pdf.save(file)
        }
        return file
    }

    @Test
    fun readsWordsParagraphsAndChaptersWithoutRunningHeads() {
        val result = runBlocking { DocumentImportPipeline.importFile(context, book()) }
        val text = result.words.joinToString(" ")

        assertTrue(text, "On page 2 the water runs slowly past the old mill and the wooden bridge," in text)
        assertFalse(text, "Quiet River" in text)
        assertEquals(listOf("Chapter Heading Number One", "Chapter Heading Number Two"), result.chapters.map { it.title })
        assertEquals("Chapter", result.words[result.chapters[1].wordIndex])
        // A paragraph may run on to the next page, but not into the next chapter
        assertTrue(result.blockEnds.kindAt(result.words.indexOf("back.").also { assertTrue(text, it > 0) }) != null)
    }
}
