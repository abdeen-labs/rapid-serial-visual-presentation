package com.abdeen.strobe.engine

/**
 * Pure ORP (Optimal Recognition Point) anchor calculation and WordPop animation math.
 * Covers Arabic, Hebrew, and all RTL scripts via [UnicodeScript].
 */
object WordOrp {
    data class WordParts(
        val anchorCodePointOffset: Int,
        val anchorCharStart: Int,
        val anchorCharEnd: Int,
        val isRtl: Boolean,
        val isCursiveJoining: Boolean,
    )

    fun parts(word: String): WordParts {
        if (word.isEmpty()) return WordParts(0, 0, 0, isRtl = false, isCursiveJoining = false)

        // Track only the first 5 letter/digit positions (orpLetterPosition caps at 4).
        val charStarts = IntArray(5)
        val charEnds = IntArray(5)
        val cpOffsets = IntArray(5)
        var letterCount = 0
        var cpIndex = 0
        var charIndex = 0

        while (charIndex < word.length) {
            val cp = word.codePointAt(charIndex)
            val charLen = Character.charCount(cp)
            if (Character.isLetter(cp) || UnicodeScript.isDecimalDigit(cp)) {
                if (letterCount < 5) {
                    charStarts[letterCount] = charIndex
                    charEnds[letterCount] = charIndex + charLen
                    cpOffsets[letterCount] = cpIndex
                }
                letterCount++
            }
            cpIndex++
            charIndex += charLen
        }

        val isRtl = UnicodeScript.isRtlWord(word)
        val isCursive = UnicodeScript.hasCursiveJoining(word)

        if (letterCount == 0) {
            val midCp = cpIndex / 2
            val start = word.offsetByCodePoints(0, midCp.coerceAtMost(cpIndex))
            val end = if (start < word.length) start + Character.charCount(word.codePointAt(start)) else start
            return WordParts(midCp, start, end, isRtl, isCursive)
        }

        val pos = if (letterCount <= 3 && word.codePoints().anyMatch { UnicodeScript.isHanIdeograph(it) }) {
            letterCount / 2
        } else {
            orpLetterPosition(letterCount)
        }

        return WordParts(
            anchorCodePointOffset = cpOffsets[pos],
            anchorCharStart = charStarts[pos],
            anchorCharEnd = charEnds[pos],
            isRtl = isRtl,
            isCursiveJoining = isCursive,
        )
    }

    /** 1 -> 0, 2..5 -> 1, 6..9 -> 2, 10..13 -> 3, 14+ -> 4 */
    fun orpLetterPosition(letterCount: Int): Int = when {
        letterCount < 2 -> 0
        letterCount <= 5 -> 1
        letterCount <= 9 -> 2
        letterCount <= 13 -> 3
        else -> 4
    }

    fun clampedAnchorOffset(
        idealOffset: Float,
        wordWidth: Float,
        availableWidth: Float,
    ): Float {
        val slack = (availableWidth - wordWidth) / 2f
        if (slack <= 0f) return 0f
        return idealOffset.coerceIn(-slack, slack)
    }
}

object WordPopMath {
    const val START_SCALE = 0.8f
    const val PEAK_SCALE = 1.06f
    const val RISE_FRACTION = 0.55
    const val INTERVAL_FRACTION = 0.5
    const val MAX_DURATION_SECONDS = 0.18

    fun durationSeconds(wordsPerMinute: Int, wordIntervalSeconds: Double? = null): Double {
        val baseInterval = 60.0 / wordsPerMinute.coerceAtLeast(1).toDouble()
        val time = maxOf(0.0, minOf(baseInterval, wordIntervalSeconds ?: baseInterval))
        return minOf(MAX_DURATION_SECONDS, time * INTERVAL_FRACTION)
    }

    /** Fraction across the word [0..1] where the anchor center lies. */
    fun anchorFractionX(anchorLeft: Float, anchorRight: Float, totalWidth: Float): Float {
        if (totalWidth <= 0f) return 0.5f
        return (((anchorLeft + anchorRight) / 2f) / totalWidth).coerceIn(0f, 1f)
    }
}
