package com.abdeen.strobe.speech

import org.junit.Assert.assertEquals
import org.junit.Test

class NeuTtsSpokenTextTest {
    private fun said(word: String) = NeuTtsMiniSynthesizer.spokenEnglish(word)

    @Test
    fun spellsRomanizedSanskritAsEnglishDoes() {
        assertEquals("Krishna", said("Kṛṣṇa"))
        assertEquals("moksha,", said("mokṣa,"))
        assertEquals("Patanjali’s", said("Patañjali’s"))
        assertEquals("gyana", said("jñāna"))
        assertEquals("(Chandogya", said("(Chāndogya"))
        assertEquals("chitta", said("citta"))
        assertEquals("Sutra", said("SŪTRA"))
    }

    @Test
    fun keepsEnglishAndDropsOtherScripts() {
        assertEquals("“don’t", said("“don’t"))
        assertEquals("2023.", said("2023."))
        assertEquals("IIT", said("IIT"))
        assertEquals("Chapter", said("CHAPTER"))
        assertEquals("", said("ॐ"))
    }
}
