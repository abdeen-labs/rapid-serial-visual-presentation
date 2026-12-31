package com.abdeen.strobe.engine

/**
 * Stricter sentence-end detection for blank sentence breaks and reread navigation.
 * Rejects abbreviations, initials, dotted abbreviations, list labels, and Japanese
 * quotative particles following a quoted sentence.
 */
object SentenceBreak {
    const val LONGEST_SENTENCE = 200
    const val NEAR_START = 2

    private val ABBREVIATIONS: Set<String> = buildSet {
        val titles = listOf("Mr", "Mrs", "Ms", "Dr", "Prof", "Rev", "St", "Jr", "Sr")
        addAll(titles)
        addAll(titles.map { it.uppercase() })
        addAll(
            listOf(
                "Mx", "Messrs", "Mmes", "Drs", "Fr", "Hon", "Rt", "Sen", "Rep", "Gov", "Pres",
                "Gen", "Adm", "Capt", "Cmdr", "Col", "Lt", "Maj", "Sgt", "Cpl", "Pvt",
                "Msgr", "Mgr", "Mme", "Mlle", "Sra", "Srta", "Dra", "Sig", "Dott",
                "Ste", "Mt", "Ft", "Inc", "Ltd", "Co", "Corp", "Bros",
                "vs", "v", "cf", "Cf", "viz", "al", "ed", "eds", "trans",
                "Vol", "Vols", "Fig", "Figs", "Ch", "Chap", "Sec", "Eq", "Eqs",
                "bzw", "vgl", "ggf", "sog", "evtl", "inkl", "ca",
            )
        )
    }

    fun endsSentence(index: Int, words: List<String>): Boolean {
        if (index < 0 || index + 1 >= words.size) return false
        val word = words[index]
        if (word.isEmpty()) return false
        val lastCp = word.codePointBefore(word.length)
        if (isWordEnding(lastCp)) return false
        return scanSentenceEnd(index, words)
    }

    private fun scanSentenceEnd(index: Int, words: List<String>): Boolean {
        val word = words[index]
        if (!PunctuationMarks.contains(PunctuationMarks.marks(word), PunctuationMarks.SENTENCE_END)) {
            return false
        }
        val afterPeriod = endsInBarePeriod(word)
        if (afterPeriod) {
            val (partStart, part) = periodClosedPart(word)
            if (isAbbreviation(part)) return false
            if (partStart == 0 && isListLabel(part) &&
                (index == 0 || endsSentenceOrIntroducesList(words[index - 1]))
            ) {
                return false
            }
        }
        return startsSentence(words[index + 1], afterPeriod)
    }

    private fun endsInBarePeriod(word: String): Boolean {
        val cps = word.codePoints().toArray()
        return cps.size >= 2 && cps.last() == '.'.code && UnicodeScript.isWordLetterOrDigit(cps[cps.size - 2])
    }

    private fun periodClosedPart(word: String): Pair<Int, IntArray> {
        val cps = word.codePoints().toArray()
        val end = cps.size - 1
        var start = end
        while (start > 0 && !isSeparator(cps[start - 1])) start--
        while (start < end && !UnicodeScript.isWordLetterOrDigit(cps[start])) start++
        return start to cps.copyOfRange(start, end)
    }

    private fun isAbbreviation(part: IntArray): Boolean {
        if (part.isEmpty()) return false
        if (part.size == 1 && isInitial(part[0])) return true
        if (isDottedAbbreviation(part)) return true
        return String(part, 0, part.size) in ABBREVIATIONS
    }

    private fun isInitial(cp: Int): Boolean {
        val type = Character.getType(cp).toByte()
        return type == Character.UPPERCASE_LETTER ||
            type == Character.TITLECASE_LETTER ||
            (type == Character.OTHER_LETTER && cp in 0x0600..0x06FF)
    }

    private fun isDottedAbbreviation(part: IntArray): Boolean {
        var hasPeriod = false
        var groupLen = 0
        for (cp in part) {
            if (cp == '.'.code) {
                if (groupLen == 0) return false
                hasPeriod = true
                groupLen = 0
            } else if (Character.isAlphabetic(cp)) {
                groupLen++
                if (groupLen > 3) return false
            } else {
                return false
            }
        }
        return hasPeriod && groupLen > 0
    }

    private fun isListLabel(part: IntArray): Boolean {
        if (part.isEmpty()) return false
        if (part.size == 1 && Character.getType(part[0]).toByte() == Character.LOWERCASE_LETTER) return true
        var groupLen = 0
        for (cp in part) {
            when {
                cp in '0'.code..'9'.code -> {
                    groupLen++
                    if (groupLen > 2) return false
                }
                cp == '.'.code && groupLen > 0 -> groupLen = 0
                else -> return false
            }
        }
        return groupLen > 0
    }

    private fun endsSentenceOrIntroducesList(word: String): Boolean {
        if (word.isEmpty()) return false
        val last = word.codePointBefore(word.length)
        if (last == ':'.code || last == 0xFF1A) return true
        return PunctuationMarks.contains(PunctuationMarks.marks(word), PunctuationMarks.SENTENCE_END)
    }

    private fun startsSentence(word: String, afterPeriod: Boolean): Boolean {
        var i = 0
        while (i < word.length) {
            val cp = word.codePointAt(i)
            i += Character.charCount(cp)
            when {
                cp in 'A'.code..'Z'.code -> return true
                cp in 'a'.code..'z'.code -> return false
                cp in '0'.code..'9'.code -> return !afterPeriod
                cp < 0x80 -> continue
                else -> when (Character.getType(cp).toByte()) {
                    Character.UPPERCASE_LETTER, Character.TITLECASE_LETTER -> return true
                    Character.OTHER_LETTER -> return !isQuotativeParticle(word)
                    Character.LOWERCASE_LETTER -> return false
                    Character.DECIMAL_DIGIT_NUMBER, Character.LETTER_NUMBER, Character.OTHER_NUMBER ->
                        return !afterPeriod
                    else -> continue
                }
            }
        }
        return false
    }

    private fun isQuotativeParticle(word: String): Boolean {
        val cps = word.codePoints().toArray()
        if (cps.isEmpty()) return false
        val start = when {
            cps[0] == 0x3068 -> 1 // と
            cps.size >= 2 && cps[0] == 0x3063 && cps[1] == 0x3066 -> 2 // って
            else -> return false
        }
        for (i in start until cps.size) {
            if (Character.isAlphabetic(cps[i])) return false
        }
        return true
    }

    private fun isWordEnding(cp: Int): Boolean =
        cp in 'a'.code..'z'.code || cp in 'A'.code..'Z'.code || cp in '0'.code..'9'.code ||
            cp == ','.code || cp == ';'.code || cp == ':'.code || cp == '-'.code ||
            cp == 0x2013 || cp == 0x2014 ||
            (cp >= 0x80 && UnicodeScript.isWordLetterOrDigit(cp))

    private fun isSeparator(cp: Int): Boolean =
        cp == '-'.code || cp == '/'.code || cp in 0x2010..0x2015

    fun sentenceStart(
        at: Int,
        words: List<String>,
        blockEnds: BlockEnds = BlockEnds.NONE,
        startsChapter: (Int) -> Boolean = { false },
    ): Int {
        if (words.isEmpty()) return 0
        var start = at.coerceIn(0, words.lastIndex)
        val earliest = (start - LONGEST_SENTENCE).coerceAtLeast(0)
        while (start > earliest) {
            if (startsChapter(start) ||
                endsSentence(start - 1, words) ||
                blockEnds.pauseAfter(start - 1, words) == BlockEnds.Kind.BLOCK
            ) {
                break
            }
            start--
        }
        return start
    }

    fun rereadStart(
        from: Int,
        words: List<String>,
        blockEnds: BlockEnds = BlockEnds.NONE,
        startsChapter: (Int) -> Boolean = { false },
    ): Int? {
        if (from <= 0 || from >= words.size) return null
        val start = sentenceStart(from, words, blockEnds, startsChapter)
        if (start <= 0 || from - start > NEAR_START) return start
        return sentenceStart(start - 1, words, blockEnds, startsChapter)
    }
}
