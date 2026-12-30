package com.abdeen.strobe.speech

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import java.io.File

class KokoroPronunciationsTest {
    private fun said(word: String, next: String? = null) = EnglishSpokenText.spoken(word, next)

    @Test
    fun writesWordsAsTheLexiconHasThem() {
        assertEquals("don't", said("don’t"))
        assertEquals("yes,", said("“yes,”"))
        assertEquals("twenty twenty three.", said("2023."))
        assertEquals("one thousand two hundred fifty", said("1,250"))
        assertEquals("two point four seven", said("2.47"))
        assertEquals("twentieth", said("20th"))
        assertEquals("ninety percent", said("90%"))
        assertEquals("thirteen", said("XIII"))
        assertEquals("I", said("I"))
        assertEquals("", said("ॐ"))
        assertEquals("thee", said("the", "end"))
        assertEquals("the", said("the", "body"))
    }

    @Test
    fun worksOutTheWordsTheLexiconLacks() {
        val lexicon = File.createTempFile("lexicon", ".txt")
        lexicon.writeText("make m ˌ A k\nchange ʧ ˈ A n ʤ\nrealize ɹ ˈ i ə l ˌ I z\nback b ˈ æ k\nbend b ˈ ɛ n d\n")
        val out = KokoroPronunciations.pronounce(
            listOf("make", "makes", "changes", "changed", "realised", "backbend", "DNA", "mokṣa", "kṛṣṇa’s"),
            lexicon,
        )

        assertFalse("make" in out)
        assertEquals("m ˌ A k s", out["makes"])
        assertEquals("ʧ ˈ A n ʤ ᵻ z", out["changes"])
        assertEquals("ʧ ˈ A n ʤ d", out["changed"])
        assertEquals("ɹ ˈ i ə l ˌ I z d", out["realised"])
        assertEquals("b ˈ æ k b ˌ ɛ n d", out["backbend"])
        assertEquals("d i ɛ n ˈ A", out["dna"])
        assertEquals("m ˈ O k ʃ ə", out["mokṣa"])
        assertEquals("k ɹ ˈ ɪ ʃ n ə z", out["kṛṣṇa's"])
        assertEquals("ð ə", out["the"])
    }
}
