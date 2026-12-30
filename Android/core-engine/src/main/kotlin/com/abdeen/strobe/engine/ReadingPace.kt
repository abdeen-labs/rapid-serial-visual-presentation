package com.abdeen.strobe.engine

/**
 * Computes a document's average base-interval multiplier under [TimingSnapshot],
 * so overall reading speed includes pauses, compounds, acronyms, complexity, and breaks.
 */
object ReadingPace {
    fun factor(
        words: List<String>,
        complexityScores: FloatArray?,
        blockEnds: BlockEnds = BlockEnds.NONE,
        chapters: List<Chapter> = emptyList(),
        timing: TimingSnapshot,
    ): Double {
        if (words.isEmpty()) return 1.0
        val announced = RSVPEngine.announcedChapters(chapters, words.size)
        val filteredBlocks = blockEnds.droppingEnds(announced.keys)
        var totalBaseIntervals = 0.0
        for (i in words.indices) {
            totalBaseIntervals += RSVPEngine.interval(
                index = i,
                words = words,
                complexityScores = complexityScores,
                blockEnds = filteredBlocks,
                timing = timing,
                baseIntervalSeconds = 1.0,
            )
            val nextStartsChapter = (i + 1) in announced
            if (RSVPEngine.breaksAfterWord(i, words, filteredBlocks, nextStartsChapter, timing)) {
                totalBaseIntervals += RSVPEngine.sentenceBreakInterval(timing, baseIntervalSeconds = 1.0)
            }
        }
        val avg = totalBaseIntervals / words.size.toDouble()
        return if (avg.isFinite() && avg > 0.0) avg else 1.0
    }
}
