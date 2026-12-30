package com.abdeen.strobe.engine

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class CoreEngineTest {

    @Test
    fun tokenizerSplitsDashesAndPreservesSuspendedHyphens() {
        assertEquals(listOf("elements—", "stone"), Tokenizer.tokenize("elements—stone"))
        assertEquals(listOf("wait--", "what"), Tokenizer.tokenize("wait--what"))
        assertEquals(listOf("pre-", "and", "post-war"), Tokenizer.tokenize("pre- and post-war"))
        assertEquals(listOf("1990–1995"), Tokenizer.tokenize("1990–1995"))
        assertEquals(listOf("well-known"), Tokenizer.tokenize("well-known"))
    }

    @Test
    fun tokenizerJoinsWordsBrokenAcrossLines() {
        assertEquals(listOf("the", "conscious", "mind"), Tokenizer.tokenize("the con-\nscious mind"))
        assertEquals(listOf("the", "react", "now"), Tokenizer.tokenize("the re-\nact now"))
    }

    @Test
    fun tokenizerJoinsNumberUnitsAndRespectsBoundaries() {
        assertEquals(listOf("2000 BCE"), Tokenizer.tokenize("2000 BCE"))
        assertEquals(listOf("44 B.C."), Tokenizer.tokenize("44 B.C."))
        assertEquals(listOf("AD 79"), Tokenizer.tokenize("AD 79"))
        assertEquals(listOf("10:30 PM"), Tokenizer.tokenize("10:30 PM"))
        assertEquals(listOf("5 p.m."), Tokenizer.tokenize("5 p.m."))
        // Undotted lowercase designators never join
        assertEquals(listOf("10", "am"), Tokenizer.tokenize("10 am"))
        assertEquals(listOf("$5", "PM"), Tokenizer.tokenize("$5 PM"))
    }

    @Test
    fun punctuationMarksAndCompoundAndAcronymTiming() {
        assertTrue(PunctuationMarks.contains(PunctuationMarks.marks("home.\""), PunctuationMarks.SENTENCE_END))
        assertTrue(PunctuationMarks.contains(PunctuationMarks.marks("home.\""), PunctuationMarks.BRACKET))
        assertTrue(PunctuationMarks.contains(PunctuationMarks.marks("wait..."), PunctuationMarks.ELLIPSIS))
        assertFalse(PunctuationMarks.contains(PunctuationMarks.marks("wait..."), PunctuationMarks.SENTENCE_END))
        assertEquals(PunctuationMarks.NONE, PunctuationMarks.marks("3.14"))
        assertEquals(PunctuationMarks.NONE, PunctuationMarks.marks("1,000"))

        assertEquals(0.5, CompoundWord.additionalIntervals("wedge-shaped"), 1e-6)
        assertEquals(1.5, CompoundWord.additionalIntervals("state-of-the-art"), 1e-6)
        assertEquals(0.0, CompoundWord.additionalIntervals("x-ray"), 1e-6)

        assertEquals(0.5, Acronym.additionalIntervals(0, listOf("FBI")), 1e-6)
        assertEquals(0.75, Acronym.additionalIntervals(0, listOf("NASA")), 1e-6)
        // Run of 3+ all-caps words is a shouted passage, not acronyms
        assertEquals(0.0, Acronym.additionalIntervals(1, listOf("STOP", "RIGHT", "NOW")), 1e-6)
        // List separated by commas keeps acronym timing
        assertEquals(0.5, Acronym.additionalIntervals(0, listOf("PNG,", "JPEG,", "GIF")), 1e-6)
    }

    @Test
    fun sentenceBreaksSkipAbbreviationsAndFindRereadStart() {
        val words = listOf("Mr.", "Smith", "went", "home.", "He", "slept.")
        assertFalse(SentenceBreak.endsSentence(0, words))
        assertTrue(SentenceBreak.endsSentence(3, words))
        assertEquals(0, SentenceBreak.rereadStart(3, words))
        assertEquals(0, SentenceBreak.rereadStart(4, words)) // within nearStart -> previous sentence
        assertEquals(4, SentenceBreak.sentenceStart(5, words))
    }

    @Test
    fun blockEndsRoundTripVarintStorage() {
        val builder = BlockEnds.Builder()
        builder.mark(4, BlockEnds.Kind.BLOCK)
        builder.mark(7, BlockEnds.Kind.CELL)
        builder.mark(10, BlockEnds.Kind.BLOCK)
        builder.mark(10, BlockEnds.Kind.CELL) // BLOCK stays BLOCK
        val ends = builder.build()
        val encoded = BlockEndStorage.encode(ends)
        assertNotNull(encoded)
        val decoded = BlockEndStorage.decode(encoded)
        assertEquals(ends, decoded)
        // Continuation lowercase word suppresses block pause
        val words = listOf("a", "b", "c", "d", "split", "continued")
        assertNull(decoded.pauseAfter(4, words))
    }

    @Test
    fun orpCoversArabicAndHebrewRtl() {
        val ltr = WordOrp.parts("reading")
        assertFalse(ltr.isRtl)
        assertEquals(2, ltr.anchorCodePointOffset)

        val arabic = WordOrp.parts("المستقبل")
        assertTrue(arabic.isRtl)
        assertTrue(arabic.isCursiveJoining)

        val hebrew = WordOrp.parts("שלום")
        assertTrue(hebrew.isRtl)
        assertFalse(hebrew.isCursiveJoining)
    }

    @Test
    fun speedRampAndEngineAdvanceAndPullInFix() {
        var nowNanos = 0L
        val engine = RSVPEngine(scope = null, nanoClock = { nowNanos })
        engine.wordsPerMinute = 300 // 0.2s per word
        engine.speedRamp = SpeedRamp(isEnabled = true, startFraction = 0.5, durationSeconds = 10.0)
        engine.load(listOf("One", "two", "three.", "Four", "five"))
        engine.play()
        assertTrue(engine.isPlaying)
        // Half-speed at start => ~0.4s
        assertEquals(0.4, engine.nextIntervalSeconds(), 1e-3)
        // Pull deadline earlier at 0.05s by raising WPM to 1000
        nowNanos = 50_000_000L
        engine.wordsPerMinute = 1000
        engine.advance()
        assertEquals(1, engine.currentIndex)
        // Verify rampElapsed tracked actual pulled-in duration (~0.17s), not un-shortened 0.4s
        assertTrue("rampElapsed=${engine.rampElapsedSeconds}", engine.rampElapsedSeconds < 0.25)
    }

    @Test
    fun chapterHeadingDeduplicatesMatchingTitle() {
        val words = listOf("Chapter", "One:", "The", "Beginning", "It", "was", "dark.")
        val chapters = mapOf(0 to Chapter("1: The Beginning", 0))
        val starts = ChapterHeading.readingStarts(chapters, words)
        assertEquals(4, starts[0])
    }

    @Test
    fun enclosingMarksTracksNestedQuotesAndParentheses() {
        val words = listOf("“Hello", "(my", "dear", "friend)", "today.”", "Outside")
        val marks = EnclosingMarks.build(words, emptyList())
        assertEquals("“(", marks.stackAt(2).marks)
        assertEquals("“", marks.stackAt(4).marks)
        assertEquals("", marks.stackAt(5).marks)
    }

    @Test
    fun readingPaceAndStatisticsComputeAccurately() {
        val words = listOf("Hello,", "world.", "This", "is", "fast.")
        val timing = TimingSnapshot(sentencePauseEnabled = true, sentencePauseMultiplier = 1.5)
        val factor = ReadingPace.factor(words, null, timing = timing)
        assertTrue("Expected factor > 1.0, got $factor", factor > 1.0)

        var tracker = ReadingSessionTracker("doc-1")
        assertNull(tracker.play(0L, playedWords = 0, isVoiced = false))
        tracker.pause(10_000L, playedWords = 50)
        val session = tracker.finish(10_000L, playedWords = 50)
        assertNotNull(session)
        val stats = ReadingStatistics.compute(listOf(session!!), ReadingStatistics.Period.WEEK, nowEpochMs = 10_000L)
        assertEquals(50, stats.total.words)
        assertEquals(1, stats.sessionCount)
    }
}
