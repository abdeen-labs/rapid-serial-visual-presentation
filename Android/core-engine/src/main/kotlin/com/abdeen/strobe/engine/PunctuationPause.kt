package com.abdeen.strobe.engine

import kotlinx.serialization.Serializable

/**
 * Bitmask of pause-worthy punctuation marks found on a word.
 * Mirrors Strobe's PunctuationMarks semantics: only trailing marks count,
 * except fused em dashes / "--" / ellipses inside a token.
 */
object PunctuationMarks {
    const val NONE = 0
    const val SENTENCE_END = 1 shl 0
    const val CLAUSE = 1 shl 1
    const val DASH = 1 shl 2
    const val ELLIPSIS = 1 shl 3
    const val BRACKET = 1 shl 4

    fun contains(mask: Int, flag: Int): Boolean = (mask and flag) != 0

    fun marks(word: String): Int {
        if (word.isEmpty()) return NONE
        var hasCandidate = false
        for (i in word.indices) {
            val c = word[i].code
            if (c >= 0x80 || CANDIDATE_ASCII[c]) {
                hasCandidate = true
                break
            }
        }
        if (!hasCandidate) return NONE
        return scanMarks(word)
    }

    private val CANDIDATE_ASCII = BooleanArray(128).apply {
        for (c in charArrayOf('.', '!', '?', ',', ';', ':', '-', ')', ']', '}', '"')) {
            this[c.code] = true
        }
    }

    private enum class ScalarKind {
        PERIOD, SENTENCE_ENDER, CLAUSE, EM_DASH, EN_DASH, HYPHEN, ELLIPSIS, BRACKET, TRANSPARENT, OTHER
    }

    private fun kindOf(cp: Int): ScalarKind = when (cp) {
        '.'.code -> ScalarKind.PERIOD
        '!'.code, '?'.code,
        0x3002, 0xFF01, 0xFF1F, 0x061F, 0x06D4 -> ScalarKind.SENTENCE_ENDER
        ','.code, ';'.code, ':'.code,
        0x3001, 0xFF0C, 0xFF1B, 0xFF1A, 0x060C, 0x061B -> ScalarKind.CLAUSE
        0x2014, 0x2015, 0x2E3A, 0x2E3B -> ScalarKind.EM_DASH
        0x2013 -> ScalarKind.EN_DASH
        '-'.code -> ScalarKind.HYPHEN
        0x2026 -> ScalarKind.ELLIPSIS
        ')'.code, ']'.code, '}'.code, '"'.code,
        0x201D, 0x201C, 0x00BB, 0x00AB, 0x203A, 0x2039,
        0x300D, 0x300F, 0xFF09, 0x3011, 0x300B, 0x3009 -> ScalarKind.BRACKET
        '\''.code, 0x2019, 0x2018,
        in 0x200B..0x200F, 0x2060, 0xFEFF -> ScalarKind.TRANSPARENT
        else -> ScalarKind.OTHER
    }

    private fun scanMarks(word: String): Int {
        val cps = word.codePoints().toArray()
        var mask = NONE
        var canEndSentence = true
        var end = cps.size

        loop@ while (end > 0) {
            val idx = end - 1
            end = idx
            when (kindOf(cps[idx])) {
                ScalarKind.PERIOD -> {
                    var length = 1
                    while (end > 0 && kindOf(cps[end - 1]) == ScalarKind.PERIOD) {
                        end--
                        length++
                    }
                    if (length >= 3) {
                        mask = mask or ELLIPSIS
                    } else if (canEndSentence) {
                        mask = mask or SENTENCE_END
                        canEndSentence = false
                    }
                }
                ScalarKind.SENTENCE_ENDER -> {
                    if (canEndSentence) mask = mask or SENTENCE_END
                    canEndSentence = false
                }
                ScalarKind.CLAUSE -> {
                    mask = mask or CLAUSE
                    canEndSentence = false
                }
                ScalarKind.EM_DASH, ScalarKind.EN_DASH, ScalarKind.HYPHEN -> {
                    mask = mask or DASH
                    canEndSentence = false
                }
                ScalarKind.ELLIPSIS -> {
                    mask = mask or ELLIPSIS
                }
                ScalarKind.BRACKET -> {
                    mask = mask or BRACKET
                }
                ScalarKind.TRANSPARENT -> Unit
                ScalarKind.OTHER -> {
                    end = idx + 1
                    break@loop
                }
            }
        }

        // Scan remaining prefix for fused em dashes, "--", or ellipses.
        var hasPotentialInternal = false
        for (i in 0 until end) {
            val cp = cps[i]
            if (cp == '-'.code || cp == '.'.code || cp == 0x2014 || cp == 0x2015 ||
                cp == 0x2E3A || cp == 0x2E3B || cp == 0x2026
            ) {
                hasPotentialInternal = true
                break
            }
        }
        if (!hasPotentialInternal) return mask

        var hasWordChar = false
        var hyphenRun = 0
        var periodRun = 0
        for (i in 0 until end) {
            val cp = cps[i]
            val k = kindOf(cp)
            hyphenRun = if (k == ScalarKind.HYPHEN) hyphenRun + 1 else 0
            periodRun = if (k == ScalarKind.PERIOD) periodRun + 1 else 0
            if (k == ScalarKind.OTHER) {
                if (!hasWordChar) {
                    hasWordChar = UnicodeScript.isWordLetterOrDigit(cp)
                }
            } else if (hasWordChar) {
                if (k == ScalarKind.EM_DASH || hyphenRun == 2) mask = mask or DASH
                if (k == ScalarKind.ELLIPSIS || periodRun == 3) mask = mask or ELLIPSIS
            }
        }
        return mask
    }
}

@Serializable
data class PunctuationPauses(
    val clause: Double = 1.3,
    val dash: Double = 1.4,
    val ellipsis: Double = 1.5,
    val bracket: Double = 1.2,
) {
    fun multiplier(forMarks: Int, sentenceEnd: Double): Double {
        var m = 1.0
        if (PunctuationMarks.contains(forMarks, PunctuationMarks.SENTENCE_END)) m = maxOf(m, sentenceEnd)
        if (PunctuationMarks.contains(forMarks, PunctuationMarks.CLAUSE)) m = maxOf(m, clause)
        if (PunctuationMarks.contains(forMarks, PunctuationMarks.DASH)) m = maxOf(m, dash)
        if (PunctuationMarks.contains(forMarks, PunctuationMarks.ELLIPSIS)) m = maxOf(m, ellipsis)
        if (PunctuationMarks.contains(forMarks, PunctuationMarks.BRACKET)) m = maxOf(m, bracket)
        return m
    }
}
