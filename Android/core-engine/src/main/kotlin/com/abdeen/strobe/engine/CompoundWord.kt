package com.abdeen.strobe.engine

/**
 * Extra timing for tokens joining multiple words (`wedge-shaped`,
 * `state-of-the-art`, `1990–1995`, `and/or`, and number units like `2000 BCE`).
 */
object CompoundWord {
    const val ADDITIONAL_PART_WEIGHT = 0.5
    const val MAXIMUM_TIMED_PARTS = 4

    fun additionalIntervals(word: String): Double {
        val parts = partCount(word).coerceAtMost(MAXIMUM_TIMED_PARTS)
        return (parts - 1) * ADDITIONAL_PART_WEIGHT
    }

    fun partCount(word: String): Int {
        var hasJoiner = false
        for (i in word.indices) {
            val c = word[i].code
            if (c == '-'.code || c == '/'.code || c == ' '.code || c in 0x2010..0x2013) {
                hasJoiner = true
                break
            }
        }
        if (!hasJoiner) return 1
        return scanParts(word)
    }

    private fun scanParts(word: String): Int {
        var parts = 0
        var wordChars = 0
        var joinerRun = 0
        var i = 0
        while (i < word.length) {
            val cp = word.codePointAt(i)
            i += Character.charCount(cp)
            if (isJoiner(cp)) {
                joinerRun++
                continue
            }
            if (joinerRun == 1) {
                if (wordChars >= 2) parts++
                wordChars = 0
            }
            joinerRun = 0
            if (UnicodeScript.isWordLetterOrDigit(cp)) wordChars++
        }
        if (wordChars >= 2) parts++
        return maxOf(1, parts)
    }

    private fun isJoiner(cp: Int): Boolean =
        cp == '-'.code || cp == '/'.code || cp == ' '.code || cp in 0x2010..0x2013
}
