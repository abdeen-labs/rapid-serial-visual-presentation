package com.abdeen.strobe.engine

import java.text.Bidi

/**
 * Unicode script and RTL utilities shared across engine, import, and UI.
 * Unlike upstream Strobe (which checked Arabic blocks only in WordView and
 * PassageView), this covers Hebrew, Syriac, Thaana, N'Ko, and presentation
 * forms so ORP alignment, pop origin, and passage layout work for all RTL scripts.
 */
object UnicodeScript {
    fun isArabicCodePoint(cp: Int): Boolean =
        cp in 0x0600..0x06FF ||
            cp in 0x0750..0x077F ||
            cp in 0x08A0..0x08FF ||
            cp in 0xFB50..0xFDFF ||
            cp in 0xFE70..0xFEFF

    fun isHebrewCodePoint(cp: Int): Boolean =
        cp in 0x0590..0x05FF || cp in 0xFB1D..0xFB4F

    fun isRtlCodePoint(cp: Int): Boolean {
        if (isArabicCodePoint(cp) || isHebrewCodePoint(cp)) return true
        if (cp in 0x0700..0x074F || cp in 0x0780..0x07BF || cp in 0x07C0..0x07FF) return true
        val dir = Character.getDirectionality(cp)
        return dir == Character.DIRECTIONALITY_RIGHT_TO_LEFT ||
            dir == Character.DIRECTIONALITY_RIGHT_TO_LEFT_ARABIC
    }

    /** True for cursive Arabic/Syriac/N'Ko scripts where bolding a single letter breaks joining. */
    fun hasCursiveJoining(word: String): Boolean {
        var i = 0
        while (i < word.length) {
            val cp = word.codePointAt(i)
            if (isArabicCodePoint(cp) || cp in 0x0700..0x074F || cp in 0x07C0..0x07FF) return true
            i += Character.charCount(cp)
        }
        return false
    }

    /** True if the word is predominantly or contains RTL letters (Arabic, Hebrew, etc.). */
    fun isRtlWord(word: String): Boolean {
        var i = 0
        while (i < word.length) {
            val cp = word.codePointAt(i)
            if (isRtlCodePoint(cp)) return true
            i += Character.charCount(cp)
        }
        if (word.isNotEmpty()) {
            val bidi = Bidi(word, Bidi.DIRECTION_DEFAULT_LEFT_TO_RIGHT)
            return bidi.baseIsLeftToRight().not()
        }
        return false
    }

    fun isRtlDominant(words: List<String>, sampleLimit: Int = 200): Boolean {
        var rtlCount = 0
        var totalCount = 0
        for (word in words.take(sampleLimit)) {
            var i = 0
            while (i < word.length) {
                val cp = word.codePointAt(i)
                if (Character.isAlphabetic(cp)) {
                    totalCount++
                    if (isRtlCodePoint(cp)) rtlCount++
                }
                i += Character.charCount(cp)
            }
        }
        return totalCount > 0 && rtlCount * 2 > totalCount
    }

    fun isHanIdeograph(cp: Int): Boolean =
        cp in 0x4E00..0x9FFF ||
            cp in 0x3400..0x4DBF ||
            cp in 0x20000..0x2A6DF ||
            cp in 0x2A700..0x2B73F ||
            cp in 0x2B740..0x2B81F ||
            cp in 0x2B820..0x2CEAF ||
            cp in 0xF900..0xFAFF

    fun isCjkCodePoint(cp: Int): Boolean =
        isHanIdeograph(cp) ||
            cp in 0x3040..0x309F || // Hiragana
            cp in 0x30A0..0x30FF || // Katakana
            cp in 0x31F0..0x31FF || // Katakana phonetic extensions
            cp in 0xAC00..0xD7AF || // Hangul syllables
            cp in 0x1100..0x11FF || // Hangul jamo
            cp in 0x3000..0x303F || // CJK symbols and punctuation
            cp in 0xFF00..0xFFEF    // Halfwidth and fullwidth forms

    fun containsCjk(text: String): Boolean {
        var i = 0
        while (i < text.length) {
            val cp = text.codePointAt(i)
            if (isCjkCodePoint(cp)) return true
            i += Character.charCount(cp)
        }
        return false
    }

    fun isWordLetterOrDigit(cp: Int): Boolean {
        if (cp < 0x80) {
            return cp in 'a'.code..'z'.code || cp in 'A'.code..'Z'.code || cp in '0'.code..'9'.code
        }
        return Character.isAlphabetic(cp) || Character.getType(cp) == Character.DECIMAL_DIGIT_NUMBER.toInt()
    }

    fun isPunctuationCodePoint(cp: Int): Boolean {
        return when (Character.getType(cp).toByte()) {
            Character.CONNECTOR_PUNCTUATION,
            Character.DASH_PUNCTUATION,
            Character.START_PUNCTUATION,
            Character.END_PUNCTUATION,
            Character.INITIAL_QUOTE_PUNCTUATION,
            Character.FINAL_QUOTE_PUNCTUATION,
            Character.OTHER_PUNCTUATION -> true
            else -> false
        }
    }

    fun isDecimalDigit(cp: Int): Boolean =
        Character.getType(cp).toByte() == Character.DECIMAL_DIGIT_NUMBER

    /** Counts Unicode code points (roughly matching Swift grapheme count for ASCII/CJK/common scripts). */
    fun codePointCount(s: String): Int = s.codePointCount(0, s.length)
}
