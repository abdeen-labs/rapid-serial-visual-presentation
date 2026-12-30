package com.abdeen.strobe.engine

/**
 * Extra timing for letter-by-letter acronyms (`FBI`, `U.S.A.`, `PhD`, `B2B`, `COVID-19`).
 * Ignores runs of 3+ all-caps words unless separated by clause marks (lists like `PNG, JPEG, GIF`).
 */
object Acronym {
    const val ADDITIONAL_LETTER_WEIGHT = 0.25
    const val MAXIMUM_TIMED_LETTERS = 4
    const val MAXIMUM_CAPITALS = 6
    const val CAPITALS_RUN_LENGTH = 3

    fun additionalIntervals(index: Int, words: List<String>): Double {
        if (index !in words.indices) return 0.0
        val shape = shape(words[index])
        if (shape.letters <= 0) return 0.0
        if (shape.isWrittenInCapitals && isInCapitalsPassage(index, words)) return 0.0
        return (minOf(shape.letters, MAXIMUM_TIMED_LETTERS) - 1) * ADDITIONAL_LETTER_WEIGHT
    }

    fun letterCount(word: String): Int = shape(word).letters

    fun isWrittenInCapitals(word: String): Boolean {
        var hasCapital = false
        var i = 0
        while (i < word.length) {
            val cp = word.codePointAt(i)
            i += Character.charCount(cp)
            when (letterCase(cp)) {
                LetterCase.CAPITAL -> hasCapital = true
                LetterCase.LOWERCASE -> return false
                LetterCase.UNCASED -> Unit
            }
        }
        return hasCapital
    }

    private data class Shape(val letters: Int = 0, val isWrittenInCapitals: Boolean = false)

    private fun shape(word: String): Shape {
        var hasCap = false
        var capitals = 0
        var hasLower = false
        var hasDigitOrSep = false
        var allAscii = true
        for (i in word.indices) {
            val c = word[i].code
            if (c >= 0x80) {
                allAscii = false
                break
            }
            when {
                c in 'A'.code..'Z'.code -> { capitals++; hasCap = true }
                c in 'a'.code..'z'.code -> hasLower = true
                c in '0'.code..'9'.code || c == '-'.code || c == '/'.code -> hasDigitOrSep = true
            }
        }
        if (allAscii) {
            if (!hasCap) return Shape()
            if (capitals == 1 && hasLower && !hasDigitOrSep) return Shape()
        } else {
            var foundCap = false
            var i = 0
            while (i < word.length) {
                val cp = word.codePointAt(i)
                i += Character.charCount(cp)
                if (letterCase(cp) == LetterCase.CAPITAL) {
                    foundCap = true
                    break
                }
            }
            if (!foundCap) return Shape()
        }
        return scanShape(word)
    }

    private class Part {
        var capitals = 0
        private var lowercase = 0
        private var names = 0
        private var isInNumber = false
        private var isAfterApostrophe = false
        private var hasCapitalAfterApostrophe = false
        private var endsInPluralS = false

        fun addCapital() {
            if (isAfterApostrophe) {
                hasCapitalAfterApostrophe = true
                return
            }
            capitals++
            names++
            isInNumber = false
            endsInPluralS = false
        }

        fun addLowercase(isPluralEnding: Boolean) {
            if (isAfterApostrophe) return
            lowercase++
            names++
            isInNumber = false
            endsInPluralS = isPluralEnding
        }

        fun addDigit() {
            if (!isInNumber) names++
            isInNumber = true
            endsInPluralS = false
        }

        fun addAmpersand() {
            if (capitals > 0) names++
            isInNumber = false
            endsInPluralS = false
        }

        fun addApostrophe() {
            if (capitals + lowercase > 0) isAfterApostrophe = true
        }

        val letterNames: Int?
            get() {
                val plural = if (endsInPluralS) 1 else 0
                val lower = lowercase - plural
                if (hasCapitalAfterApostrophe || capitals > MAXIMUM_CAPITALS) return null
                if (lower != 0 && capitals <= lower) return null
                return names - plural
            }
    }

    private fun scanShape(word: String): Shape {
        var letters = 0
        var hasCapitalInLetters = false
        var hasCapital = false
        var hasLowercase = false
        var part = Part()

        fun finishPart() {
            val names = part.letterNames ?: return
            letters += names
            if (part.capitals > 0) hasCapitalInLetters = true
        }

        var i = 0
        while (i < word.length) {
            val cp = word.codePointAt(i)
            i += Character.charCount(cp)
            when {
                cp in '0'.code..'9'.code -> part.addDigit()
                cp == '&'.code -> part.addAmpersand()
                cp == '\''.code || cp == 0x2019 -> part.addApostrophe()
                cp == '-'.code || cp == '/'.code || cp in 0x2010..0x2015 -> {
                    finishPart()
                    part = Part()
                }
                else -> when (letterCase(cp)) {
                    LetterCase.CAPITAL -> { hasCapital = true; part.addCapital() }
                    LetterCase.LOWERCASE -> { hasLowercase = true; part.addLowercase(cp == 's'.code) }
                    LetterCase.UNCASED -> Unit
                }
            }
        }
        finishPart()

        return Shape(
            letters = if (hasCapitalInLetters && letters >= 2) letters else 0,
            isWrittenInCapitals = hasCapital && !hasLowercase,
        )
    }

    private fun isInCapitalsPassage(index: Int, words: List<String>): Boolean {
        val reach = CAPITALS_RUN_LENGTH - 1
        var first = index
        while (first > 0 && index - first < reach && isWrittenInCapitals(words[first - 1])) {
            first--
        }
        var last = index
        while (last + 1 < words.size && last - index < reach && isWrittenInCapitals(words[last + 1])) {
            last++
        }
        if (last - first + 1 < CAPITALS_RUN_LENGTH) return false
        for (k in first until last) {
            if (!PunctuationMarks.contains(PunctuationMarks.marks(words[k]), PunctuationMarks.CLAUSE)) {
                return true
            }
        }
        return false
    }

    private enum class LetterCase { UNCASED, CAPITAL, LOWERCASE }

    private fun letterCase(cp: Int): LetterCase = when {
        cp in 'A'.code..'Z'.code -> LetterCase.CAPITAL
        cp in 'a'.code..'z'.code -> LetterCase.LOWERCASE
        cp in 0x80 until 0x590 || cp in 0x1E00 until 0x2000 -> {
            when (CASE_TABLE[cp]) {
                1.toByte() -> LetterCase.CAPITAL
                2.toByte() -> LetterCase.LOWERCASE
                else -> LetterCase.UNCASED
            }
        }
        else -> LetterCase.UNCASED
    }

    private val CASE_TABLE = ByteArray(0x2000).apply {
        for (cp in (0x80 until 0x590) + (0x1E00 until 0x2000)) {
            this[cp] = when (Character.getType(cp).toByte()) {
                Character.UPPERCASE_LETTER, Character.TITLECASE_LETTER -> 1
                Character.LOWERCASE_LETTER -> 2
                else -> 0
            }
        }
    }
}
