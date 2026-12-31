package com.abdeen.strobe.speech

import com.abdeen.strobe.engine.BlockEnds
import com.abdeen.strobe.engine.TtsEngineKind
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SpeechChunkingTest {
    @Test
    fun catalogHasBothSelectableEnginesAndVoices() {
        assertEquals(20, SpeechCatalog.voicesFor(TtsEngineKind.NEUTTS_MINI_1).size)
        assertTrue(SpeechCatalog.voicesFor(TtsEngineKind.KOKORO_82M).size >= 15)
        assertTrue(SpeechCatalog.supportsLanguage(TtsEngineKind.NEUTTS_MINI_1, "fr"))
        assertTrue(SpeechCatalog.supportsLanguage(TtsEngineKind.KOKORO_82M, "en"))
    }

    @Test
    fun chunkerSplitsAtSentenceAndPreservesUtf8ByteOffsets() {
        val words = listOf("Hello", "world.", "Second", "sentence", "here")
        val chunks = SpeechChunker.chunk(words, 0, words.size, BlockEnds.NONE, enableSentenceBreaks = true).toList()
        assertEquals(2, chunks.size)
        assertTrue(chunks[0].endsWithSentenceBreak)
        assertEquals("Hello world.", chunks[0].script.text)
        assertEquals(0, chunks[0].script.wordSpans[0].utf8Start)
        assertEquals(5, chunks[0].script.wordSpans[0].utf8End)
        assertEquals(6, chunks[0].script.wordSpans[1].utf8Start)
        assertEquals(12, chunks[0].script.wordSpans[1].utf8End)
    }
}
