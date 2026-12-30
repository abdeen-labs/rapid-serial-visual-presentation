package com.abdeen.strobe.engine

/**
 * Replaces the timer inside RSVPEngine when reading aloud (NeuTTS Mini 1 or Kokoro-82M).
 */
interface WordPacer {
    var onEvent: ((PacerEvent) -> Unit)?
    fun start(context: PacerContext)
    fun stop()
    fun speedDidChange(wordsPerMinute: Int)
    fun timingDidChange(timing: TimingSnapshot)
}

data class PacerContext(
    val words: List<String>,
    val startIndex: Int,
    val chapters: Map<Int, Chapter>,
    val readingStarts: Map<Int, Int>,
    val blockEnds: BlockEnds = BlockEnds.NONE,
    val announcesChapterAtStart: Boolean,
    val wordsPerMinute: Int,
    val timing: TimingSnapshot,
    val languageHint: String = "en",
)

sealed interface PacerEvent {
    data class Word(val index: Int, val intervalSeconds: Double? = null) : PacerEvent
    data class ChapterTitle(val index: Int, val isVisible: Boolean) : PacerEvent
    data object SentenceBreak : PacerEvent
    data object Finished : PacerEvent
    data class Failed(val message: String) : PacerEvent
}
