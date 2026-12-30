package com.abdeen.strobe.engine

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * Playback engine ported from Strobe's RSVPEngine.swift.
 *
 * - Drift-free monotonic deadline anchoring via [nanoClock] (System.nanoTime by default).
 * - Shared pure [interval] and [breaksAfterWord] math matching [ReadingPace].
 * - Fixes Strobe's minor rampElapsed over-count when settings sliders pull a deadline earlier.
 * - Pluggable [WordPacer] seam for NeuTTS Mini 1 and Kokoro-82M reading aloud.
 * - Deterministic [advance] hook allows zero-sleep unit tests.
 */
class RSVPEngine(
    private val scope: CoroutineScope? = null,
    private val nanoClock: () -> Long = { System.nanoTime() },
    private val wallClockMs: () -> Long = { System.currentTimeMillis() },
) {
    data class UiState(
        val wordsSize: Int = 0,
        val currentIndex: Int = 0,
        val currentWord: String = "",
        val isPlaying: Boolean = false,
        val isAtEnd: Boolean = false,
        val chapterAnnouncement: Chapter? = null,
        val isChapterTitleVisible: Boolean = false,
        val isInSentenceBreak: Boolean = false,
        val progress: Double = 0.0,
        val effectiveWordsPerMinute: Int = ReaderLimits.DEFAULT_WPM,
        val currentWordIntervalSeconds: Double? = null,
        val wpmOverride: Int? = null,
    )

    private val _state = MutableStateFlow(UiState())
    val state: StateFlow<UiState> = _state.asStateFlow()

    var words: List<String> = emptyList()
        private set
    var currentIndex: Int = 0
        private set
    var isPlaying: Boolean = false
        private set
    var chapterAnnouncement: Chapter? = null
        private set
    var isChapterTitleVisible: Boolean = false
        private set
    var isInSentenceBreak: Boolean = false
        private set

    var complexityScores: FloatArray? = null
        private set
    var blockEnds: BlockEnds = BlockEnds.NONE
        private set

    private var chaptersByIndex: Map<Int, Chapter> = emptyMap()
    private var readingStarts: Map<Int, Int> = emptyMap()
    private var lastAnnouncedIndex: Int? = null

    private var playedWordCount: Int = 0
    var playedWordTotal: Int = 0
        private set
    var furthestPlayedIndex: Int = 0
        private set
    var currentWordIntervalSeconds: Double? = null
        private set

    var rampElapsedSeconds: Double = 0.0
        private set
    private var pausedAtMs: Long? = null
    private var tickStartNanos: Long? = null
    var scheduledDeadlineNanos: Long? = null
        private set
    private var scheduledIntervalSeconds: Double = 0.0
    private var timerJob: Job? = null

    var pacer: WordPacer? = null
        set(value) {
            if (field === value) return
            if (isPlaying) pause()
            field?.onEvent = null
            field?.stop()
            field = value
            value?.onEvent = { event -> handle(event) }
        }
    private var pacedWpm: Int? = null
    private var pacedTiming: TimingSnapshot? = null

    var languageHint: String = "en"

    var wordsPerMinute: Int = ReaderLimits.DEFAULT_WPM
        set(value) {
            field = value.coerceIn(ReaderLimits.MIN_WPM, ReaderLimits.MAX_WPM)
            onPlaybackSettingChanged()
        }

    var paceFactor: Double = 1.0
        set(value) {
            field = if (value.isFinite() && value > 0.0) value else 1.0
            onPlaybackSettingChanged()
        }

    var wpmOverride: Int? = null
        set(value) {
            field = value?.coerceIn(ReaderLimits.MIN_WPM, ReaderLimits.MAX_WPM)
            onPlaybackSettingChanged()
        }

    var speedCap: Int? = null
        set(value) {
            field = value
            onPlaybackSettingChanged()
        }

    var speedRamp: SpeedRamp = SpeedRamp()
        set(value) {
            field = value
            onPlaybackSettingChanged()
        }

    var timing: TimingSnapshot = TimingSnapshot()
        set(value) {
            field = value
            onPlaybackSettingChanged()
        }

    val effectiveWordsPerMinute: Int
        get() = minOf(wpmOverride ?: wordsPerMinute, speedCap ?: Int.MAX_VALUE)

    val currentWord: String
        get() = words.getOrNull(currentIndex) ?: ""

    val isAtEnd: Boolean
        get() = words.isNotEmpty() && currentIndex >= words.lastIndex

    val progress: Double
        get() = if (words.size > 1) currentIndex.toDouble() / words.lastIndex.toDouble()
        else if (isAtEnd) 1.0 else 0.0

    private val baseIntervalSeconds: Double
        get() {
            val factor = if (paceFactor.isFinite() && paceFactor > 0.0) paceFactor else 1.0
            val speed = effectiveWordsPerMinute.coerceAtLeast(1).toDouble() *
                speedRamp.speedFraction(rampElapsedSeconds)
            return 60.0 / (speed * factor)
        }

    fun load(
        words: List<String>,
        currentIndex: Int = 0,
        complexityScores: FloatArray? = null,
        chapters: List<Chapter> = emptyList(),
        blockEnds: BlockEnds = BlockEnds.NONE,
        languageHint: String = "en",
    ) {
        pause()
        this.words = words
        this.complexityScores = complexityScores
        this.languageHint = languageHint
        this.currentIndex = if (words.isEmpty()) 0 else currentIndex.coerceIn(0, words.lastIndex)
        furthestPlayedIndex = 0
        lastAnnouncedIndex = null
        setChapters(chapters)
        this.blockEnds = blockEnds.droppingEnds(chaptersByIndex.keys)
        emitState()
    }

    fun updateComplexityScores(scores: FloatArray?) {
        complexityScores = scores
    }

    private fun setChapters(chapters: List<Chapter>) {
        chaptersByIndex = announcedChapters(chapters, words.size)
        readingStarts = ChapterHeading.readingStarts(chaptersByIndex, words)
    }

    fun readingStartOfChapterAt(index: Int): Int = readingStarts[index] ?: index

    fun play() {
        if (isPlaying || words.isEmpty() || isAtEnd) return
        val paused = pausedAtMs
        if (paused != null && (wallClockMs() - paused) > SpeedRamp.SESSION_PAUSE_SECONDS * 1000.0) {
            rampElapsedSeconds = 0.0
        }
        pausedAtMs = null
        isPlaying = true

        val activePacer = pacer
        if (activePacer != null) {
            currentWordIntervalSeconds = null
            val ctx = PacerContext(
                words = words,
                startIndex = currentIndex,
                chapters = chaptersByIndex,
                readingStarts = readingStarts,
                blockEnds = blockEnds,
                announcesChapterAtStart = lastAnnouncedIndex != currentIndex && currentIndex in chaptersByIndex,
                wordsPerMinute = effectiveWordsPerMinute,
                timing = timing,
                languageHint = languageHint,
            )
            pacedWpm = ctx.wordsPerMinute
            pacedTiming = ctx.timing
            emitState()
            activePacer.start(ctx)
            return
        }

        if (!announceChapterIfNeeded()) {
            scheduleNextWord(anchorNanos = null)
        }
        emitState()
    }

    fun pause() {
        if (isPlaying) pausedAtMs = wallClockMs()
        isPlaying = false
        stopTimer()
        pacer?.stop()
        chapterAnnouncement?.let { chapter ->
            currentIndex = readingStartOfChapterAt(chapter.wordIndex)
        }
        chapterAnnouncement = null
        isChapterTitleVisible = false
        isInSentenceBreak = false
        wpmOverride = null
        emitState()
    }

    fun seekTo(index: Int) {
        pause()
        lastAnnouncedIndex = null
        currentIndex = if (words.isEmpty()) 0 else index.coerceIn(0, words.lastIndex)
        emitState()
    }

    fun scrubBy(delta: Int): Boolean {
        val target = currentIndex + delta
        seekTo(target)
        return currentIndex != target
    }

    fun restart() {
        seekTo(0)
    }

    fun rereadSentence(): Boolean {
        val start = SentenceBreak.rereadStart(
            from = currentIndex,
            words = words,
            blockEnds = blockEnds,
            startsChapter = { it in chaptersByIndex },
        ) ?: return false
        val wasPlaying = isPlaying
        seekTo(start)
        if (wasPlaying) play()
        return true
    }

    fun takePlayedWordCount(): Int = playedWordCount.also { playedWordCount = 0 }

    fun nextIntervalSeconds(): Double = interval(
        index = currentIndex,
        words = words,
        complexityScores = complexityScores,
        blockEnds = blockEnds,
        timing = timing,
        baseIntervalSeconds = baseIntervalSeconds,
    )

    fun sentenceBreakIntervalSeconds(): Double = sentenceBreakInterval(timing, baseIntervalSeconds)

    fun advance() {
        if (!isPlaying) return
        rampElapsedSeconds += scheduledIntervalSeconds
        val chapter = chapterAnnouncement
        if (chapter != null) {
            if (isChapterTitleVisible) {
                isChapterTitleVisible = false
                scheduleTimer(CHAPTER_FADE_SECONDS, anchorNanos = null)
            } else {
                chapterAnnouncement = null
                currentIndex = readingStartOfChapterAt(chapter.wordIndex)
                furthestPlayedIndex = maxOf(furthestPlayedIndex, currentIndex)
                if (!announceChapterIfNeeded()) {
                    scheduleNextWord(anchorNanos = null)
                }
            }
            emitState()
            return
        }

        if (currentIndex < words.lastIndex) {
            val prevDeadline = scheduledDeadlineNanos
            if (isInSentenceBreak) {
                isInSentenceBreak = false
            } else if (breaksAfterWord(currentIndex, words, blockEnds, (currentIndex + 1) in chaptersByIndex, timing)) {
                isInSentenceBreak = true
                scheduleTimer(sentenceBreakIntervalSeconds(), anchorNanos = prevDeadline)
                emitState()
                return
            }
            currentIndex++
            countPlayedWords(1)
            furthestPlayedIndex = maxOf(furthestPlayedIndex, currentIndex)
            if (!announceChapterIfNeeded()) {
                scheduleNextWord(anchorNanos = prevDeadline)
            }
            emitState()
        } else {
            pause()
        }
    }

    fun handle(event: PacerEvent) {
        if (!isPlaying) return
        when (event) {
            is PacerEvent.Word -> {
                if (event.index !in words.indices || event.index < currentIndex) return
                movePacedTo(event.index)
                currentWordIntervalSeconds = event.intervalSeconds
                rampElapsedSeconds += event.intervalSeconds ?: 0.0
                chapterAnnouncement = null
                isChapterTitleVisible = false
                isInSentenceBreak = false
                emitState()
            }
            is PacerEvent.ChapterTitle -> {
                val chapter = chaptersByIndex[event.index] ?: return
                if (event.index < currentIndex) return
                movePacedTo(event.index)
                isInSentenceBreak = false
                chapterAnnouncement = chapter
                isChapterTitleVisible = event.isVisible
                lastAnnouncedIndex = event.index
                emitState()
            }
            PacerEvent.SentenceBreak -> {
                isInSentenceBreak = true
                emitState()
            }
            PacerEvent.Finished -> {
                if (words.isNotEmpty()) movePacedTo(words.lastIndex)
                chapterAnnouncement = null
                isChapterTitleVisible = false
                isInSentenceBreak = false
                pause()
            }
            is PacerEvent.Failed -> {
                pause()
            }
        }
    }

    private fun movePacedTo(index: Int) {
        if (index < currentIndex) return
        var countedFrom = currentIndex
        chapterAnnouncement?.let { chapter ->
            countedFrom = maxOf(countedFrom, readingStartOfChapterAt(chapter.wordIndex))
        }
        countPlayedWords((index - countedFrom).coerceAtLeast(0))
        currentIndex = index
        furthestPlayedIndex = maxOf(furthestPlayedIndex, index)
    }

    private fun countPlayedWords(count: Int) {
        playedWordCount += count
        playedWordTotal += count
    }

    private fun announceChapterIfNeeded(): Boolean {
        if (lastAnnouncedIndex == currentIndex) return false
        val chapter = chaptersByIndex[currentIndex] ?: return false
        lastAnnouncedIndex = currentIndex
        chapterAnnouncement = chapter
        isChapterTitleVisible = true
        val titleWords = chapter.title.split(Regex("""\s+""")).count { it.isNotEmpty() }
        scheduleTimer((titleWords * 0.3).coerceIn(1.6, 4.0), anchorNanos = null)
        return true
    }

    private fun onPlaybackSettingChanged() {
        val activePacer = pacer
        if (activePacer != null) {
            if (!isPlaying) {
                emitState()
                return
            }
            val speed = effectiveWordsPerMinute
            if (speed != pacedWpm) {
                pacedWpm = speed
                activePacer.speedDidChange(speed)
            }
            if (isPlaying && timing != pacedTiming) {
                pacedTiming = timing
                activePacer.timingDidChange(timing)
            }
            emitState()
            return
        }
        if (!isPlaying || chapterAnnouncement != null) {
            emitState()
            return
        }
        val newInterval = if (isInSentenceBreak) sentenceBreakIntervalSeconds() else nextIntervalSeconds()
        val scheduled = scheduledDeadlineNanos
        if (scheduled == null) {
            scheduleTimer(newInterval, anchorNanos = null)
            emitState()
            return
        }
        val now = nanoClock()
        val candidate = now + (newInterval * 1_000_000_000.0).toLong()
        // Only ever pull the deadline earlier so dragging sliders can't stall playback.
        // Fix over upstream Strobe: update scheduledIntervalSeconds to match actual elapsed time.
        if (candidate < scheduled) {
            scheduledDeadlineNanos = candidate
            val start = tickStartNanos ?: now
            scheduledIntervalSeconds = ((candidate - start).coerceAtLeast(0L)) / 1_000_000_000.0
            launchWaiter(candidate)
        }
        emitState()
    }

    private fun scheduleNextWord(anchorNanos: Long?) {
        val intervalSec = nextIntervalSeconds()
        currentWordIntervalSeconds = intervalSec
        scheduleTimer(intervalSec, anchorNanos)
    }

    private fun scheduleTimer(intervalSeconds: Double, anchorNanos: Long?) {
        if (!isPlaying) return
        val now = nanoClock()
        val deltaNanos = (intervalSeconds.coerceAtLeast(0.0) * 1_000_000_000.0).toLong()
        val base = anchorNanos ?: now
        val deadline = maxOf(base + deltaNanos, now)
        tickStartNanos = now
        scheduledDeadlineNanos = deadline
        scheduledIntervalSeconds = intervalSeconds.coerceAtLeast(0.0)
        launchWaiter(deadline)
    }

    private fun launchWaiter(deadlineNanos: Long) {
        timerJob?.cancel()
        val s = scope ?: return
        timerJob = s.launch {
            val remainingNanos = deadlineNanos - nanoClock()
            if (remainingNanos > 0L) {
                delay((remainingNanos + 999_999L) / 1_000_000L)
            }
            if (isPlaying && scheduledDeadlineNanos == deadlineNanos) {
                advance()
            }
        }
    }

    private fun stopTimer() {
        timerJob?.cancel()
        timerJob = null
        tickStartNanos = null
        scheduledDeadlineNanos = null
        scheduledIntervalSeconds = 0.0
    }

    private fun emitState() {
        _state.value = UiState(
            wordsSize = words.size,
            currentIndex = currentIndex,
            currentWord = currentWord,
            isPlaying = isPlaying,
            isAtEnd = isAtEnd,
            chapterAnnouncement = chapterAnnouncement,
            isChapterTitleVisible = isChapterTitleVisible,
            isInSentenceBreak = isInSentenceBreak,
            progress = progress,
            effectiveWordsPerMinute = effectiveWordsPerMinute,
            currentWordIntervalSeconds = currentWordIntervalSeconds,
            wpmOverride = wpmOverride,
        )
    }

    companion object {
        const val CHAPTER_FADE_SECONDS = 0.25

        fun announcedChapters(chapters: List<Chapter>, wordCount: Int): Map<Int, Chapter> {
            val out = LinkedHashMap<Int, Chapter>()
            for (ch in chapters) {
                if (ch.wordIndex in 0 until wordCount.coerceAtLeast(0) && ch.title.isNotEmpty()) {
                    out.putIfAbsent(ch.wordIndex, ch)
                }
            }
            return out
        }

        fun breaksAfterWord(
            index: Int,
            words: List<String>,
            blockEnds: BlockEnds = BlockEnds.NONE,
            nextWordStartsChapter: Boolean,
            timing: TimingSnapshot,
        ): Boolean {
            if (!timing.sentenceBreakEnabled || timing.sentenceBreakLength <= 0.0 ||
                nextWordStartsChapter || index < 0 || index + 1 >= words.size
            ) {
                return false
            }
            return SentenceBreak.endsSentence(index, words) ||
                blockEnds.pauseAfter(index, words) == BlockEnds.Kind.BLOCK
        }

        fun sentenceBreakInterval(timing: TimingSnapshot, baseIntervalSeconds: Double): Double =
            if (timing.sentenceBreakEnabled) baseIntervalSeconds * timing.sentenceBreakLength.coerceAtLeast(0.0)
            else 0.0

        fun interval(
            index: Int,
            words: List<String>,
            complexityScores: FloatArray?,
            blockEnds: BlockEnds = BlockEnds.NONE,
            timing: TimingSnapshot,
            baseIntervalSeconds: Double,
        ): Double {
            val word = words.getOrNull(index) ?: ""
            var wordTime = 1.0
            if (timing.smartTimingEnabled) {
                wordTime = smartTimingMultiplier(
                    word = word,
                    percentPerLetter = timing.smartTimingPercentPerLetter,
                    minimumWordLength = timing.smartTimingMinimumWordLength,
                    punctuationBonus = !timing.sentencePauseEnabled,
                )
            }
            wordTime += CompoundWord.additionalIntervals(word)
            wordTime += Acronym.additionalIntervals(index, words)
            var result = baseIntervalSeconds * wordTime

            if (timing.sentencePauseEnabled) {
                var marks = PunctuationMarks.marks(word)
                blockEnds.pauseAfter(index, words)?.let { marks = marks or it.marks }
                result *= timing.punctuationPauses.multiplier(marks, timing.sentencePauseMultiplier)
            }

            if (timing.complexityTimingEnabled && complexityScores != null && index in complexityScores.indices) {
                result *= complexityMultiplier(
                    score = complexityScores[index].toDouble(),
                    speedUp = timing.complexitySpeedUpIntensity,
                    slowDown = timing.complexitySlowDownIntensity,
                )
            }
            return result
        }

        fun complexityMultiplier(score: Double, speedUp: Double, slowDown: Double): Double {
            val intensity = if (score < 0.5) speedUp else slowDown
            return 1.0 + (score - 0.5) * 1.2 * intensity
        }

        fun smartTimingMultiplier(
            word: String,
            percentPerLetter: Double = 4.0,
            minimumWordLength: Int = 1,
            punctuationBonus: Boolean = true,
        ): Double {
            if (word.isEmpty()) return 1.0
            val cps = word.codePoints().toArray()
            val trailingPunct = UnicodeScript.isPunctuationCodePoint(cps.last())
            var start = 0
            var end = cps.size
            while (start < end && UnicodeScript.isPunctuationCodePoint(cps[start])) start++
            while (end > start && UnicodeScript.isPunctuationCodePoint(cps[end - 1])) end--
            var letterCount = 0
            for (i in start until end) {
                if (cps[i] != ' '.code) letterCount++
            }
            var multiplier = 1.0
            if (letterCount >= minimumWordLength) {
                multiplier += letterCount * (percentPerLetter / 100.0)
            }
            if (punctuationBonus && percentPerLetter > 0.0 && trailingPunct) {
                multiplier += 0.2
            }
            return multiplier
        }

        fun holdSpeedWpm(baseWpm: Int, verticalTranslationDp: Float): Int {
            val deadZone = 15.0
            val wpmPerDp = 2.5
            val mag = abs(verticalTranslationDp.toDouble())
            val delta = if (mag > deadZone) {
                (mag - deadZone) * wpmPerDp * if (verticalTranslationDp < 0f) 1.0 else -1.0
            } else 0.0
            val step = ReaderLimits.WPM_STEP.toDouble()
            val snapped = ((baseWpm + delta) / step).roundToInt() * step
            return snapped.toInt().coerceIn(ReaderLimits.MIN_WPM, ReaderLimits.MAX_WPM)
        }
    }
}
