package com.abdeen.strobe.engine

import java.text.Normalizer

/**
 * Deduplicates chapter title announcements against the heading words at the start
 * of the chapter, independent of tokenizer splits or diacritics/case/punctuation.
 */
object ChapterHeading {
    private const val MAX_TITLE_LENGTH = 240
    private const val MAX_NUMBERING_LENGTH = 24
    const val MAX_HEADING_WORDS = 64

    private val LABELS = mapOf(
        "chapter" to "chapter", "chap" to "chapter", "ch" to "chapter", "kapitel" to "chapter",
        "chapitre" to "chapter", "capitulo" to "chapter", "capitolo" to "chapter", "hoofdstuk" to "chapter",
        "part" to "part", "pt" to "part", "teil" to "part", "partie" to "part", "parte" to "part", "deel" to "part",
        "book" to "book", "buch" to "book", "livre" to "book", "libro" to "book",
        "section" to "section", "sect" to "section", "sec" to "section",
        "volume" to "volume", "vol" to "volume", "band" to "volume", "tome" to "volume",
        "appendix" to "appendix", "anhang" to "appendix", "annexe" to "appendix", "apendice" to "appendix",
        "unit" to "unit", "lesson" to "lesson", "lecture" to "lecture", "act" to "act", "scene" to "scene",
        "canto" to "canto", "stave" to "stave", "episode" to "episode", "day" to "day", "letter" to "letter",
        "page" to "page",
    )

    private val STANDALONE_LABELS = setOf(
        "prologue", "epilogue", "introduction", "preface", "foreword", "afterword", "interlude", "conclusion",
    )

    private val NUMBER_WORDS = mapOf(
        "one" to 1, "two" to 2, "three" to 3, "four" to 4, "five" to 5, "six" to 6, "seven" to 7,
        "eight" to 8, "nine" to 9, "ten" to 10, "eleven" to 11, "twelve" to 12, "thirteen" to 13,
        "fourteen" to 14, "fifteen" to 15, "sixteen" to 16, "seventeen" to 17, "eighteen" to 18,
        "nineteen" to 19, "twenty" to 20, "thirty" to 30, "forty" to 40, "fifty" to 50,
    )

    private data class Numbering(
        val length: Int,
        val label: String?,
        val number: List<Int>,
    ) {
        fun agreesWith(other: Numbering): Boolean {
            if (label != null && other.label != null && label != other.label) return false
            return number.isEmpty() || other.number.isEmpty() || number == other.number
        }
    }

    private class Phrase {
        val tokens = ArrayList<String>()
        val letters = ArrayList<Int>()
        val ends = ArrayList<Int>()

        fun append(token: String) {
            tokens.add(token)
            letters.addAll(foldedLetters(token))
            ends.add(letters.size)
        }

        fun wordCount(expected: List<Int>, from: Int): Int? {
            val end = from + expected.size
            if (end <= 0 || end > letters.size) return null
            for (i in expected.indices) {
                if (letters[from + i] != expected[i]) return null
            }
            val matchIdx = ends.indexOf(end)
            return if (matchIdx >= 0) matchIdx + 1 else null
        }
    }

    fun readingStarts(chapters: Map<Int, Chapter>, words: List<String>): Map<Int, Int> {
        val starts = chapters.keys.sorted()
        val headingEnds = HashMap<Int, Int>()
        for (start in starts) {
            val title = chapters[start]?.title ?: continue
            val end = start + headingLength(title, start, words)
            if (end > start && end < words.size) {
                headingEnds[start] = end
            }
        }
        val result = HashMap<Int, Int>()
        for (pos in starts.indices) {
            val start = starts[pos]
            val end = headingEnds[start] ?: continue
            var uncovered: Int? = null
            for (j in pos + 1 until starts.size) {
                val inner = starts[j]
                if (inner >= end) break
                val innerEnd = headingEnds[inner]
                if (innerEnd == null || innerEnd > end) {
                    uncovered = inner
                    break
                }
            }
            result[start] = uncovered ?: end
        }
        return result
    }

    fun headingLength(title: String, start: Int, words: List<String>): Int {
        if (start !in words.indices) return 0
        val titlePhrase = Phrase()
        for (tok in title.split(Regex("""\s+"""))) {
            if (tok.isNotEmpty()) titlePhrase.append(tok)
        }
        if (titlePhrase.letters.isEmpty() || titlePhrase.letters.size > MAX_TITLE_LENGTH) return 0

        val heading = Phrase()
        var idx = start
        while (idx < words.size && heading.tokens.size < MAX_HEADING_WORDS &&
            heading.letters.size < titlePhrase.letters.size + MAX_NUMBERING_LENGTH
        ) {
            heading.append(words[idx])
            idx++
        }

        val titleNum = numbering(titlePhrase)
        val headingNum = numbering(heading)
        val titleRest = titleNum?.let { titlePhrase.letters.subList(it.length, titlePhrase.letters.size) }

        var length = heading.wordCount(titlePhrase.letters, from = 0)
        if (length == null && titleRest != null) {
            length = heading.wordCount(titleRest, from = 0)
        }
        if (length == null && headingNum != null) {
            length = heading.wordCount(titlePhrase.letters, from = headingNum.length)
        }
        if (length == null && titleRest != null && titleRest.isNotEmpty() && titleNum != null &&
            headingNum != null && titleNum.agreesWith(headingNum)
        ) {
            length = heading.wordCount(titleRest, from = headingNum.length)
        }
        if (length == null && titleRest != null && titleNum != null && headingNum != null &&
            headingNum.label != null && headingNum.label != "page" &&
            titleNum.number == headingNum.number &&
            (titleNum.label == headingNum.label || (titleNum.label == null && titleRest.isEmpty()))
        ) {
            length = heading.wordCount(emptyList(), from = headingNum.length)
        }
        if (length == null) return 0

        if (firstCase(title) == Case.UPPER) {
            val firstWordCase = (start until start + length).firstNotNullOfOrNull { firstCase(words[it]) }
            if (firstWordCase == Case.LOWER) return 0
        }
        if (start + length < words.size && startsLowercase(words[start + length])) {
            return 0
        }
        return length
    }

    private fun numbering(phrase: Phrase): Numbering? {
        if (phrase.tokens.isEmpty()) return null
        val firstRaw = foldedString(phrase.tokens[0])
        if (firstRaw.isEmpty()) return null

        val label = LABELS[firstRaw]
        if (label != null) {
            var consumed = foldedLetters(phrase.tokens[0]).size
            if (phrase.tokens.size >= 2) {
                val parsed = parseNumber(phrase.tokens[1])
                if (parsed != null) {
                    consumed += foldedLetters(phrase.tokens[1]).size
                    return Numbering(consumed, label, listOf(parsed))
                }
            }
            return Numbering(consumed, label, emptyList())
        }
        if (firstRaw in STANDALONE_LABELS) {
            return Numbering(foldedLetters(phrase.tokens[0]).size, firstRaw, emptyList())
        }
        val num = parseNumber(phrase.tokens[0])
        if (num != null) {
            return Numbering(foldedLetters(phrase.tokens[0]).size, null, listOf(num))
        }
        return null
    }

    private fun parseNumber(token: String): Int? {
        val folded = foldedString(token)
        if (folded.isEmpty()) return null
        folded.toIntOrNull()?.let { return it }
        NUMBER_WORDS[folded]?.let { return it }
        return parseRoman(folded)
    }

    private fun parseRoman(s: String): Int? {
        if (s.isEmpty() || s.length > 8) return null
        val map = mapOf('i' to 1, 'v' to 5, 'x' to 10, 'l' to 50, 'c' to 100, 'd' to 500, 'm' to 1000)
        var total = 0
        var prev = 0
        for (i in s.lastIndex downTo 0) {
            val v = map[s[i]] ?: return null
            if (v < prev) total -= v else {
                total += v
                prev = v
            }
        }
        return if (total in 1..399) total else null
    }

    private fun foldedString(token: String): String {
        val cps = foldedLetters(token)
        return String(cps.toIntArray(), 0, cps.size)
    }

    private fun foldedLetters(text: String): List<Int> {
        var allAscii = true
        for (c in text) {
            if (c.code >= 0x80) {
                allAscii = false
                break
            }
        }
        val source = if (allAscii) {
            text
        } else {
            Normalizer.normalize(text, Normalizer.Form.NFKD)
        }
        val out = ArrayList<Int>(source.length)
        var i = 0
        while (i < source.length) {
            val cp = source.codePointAt(i)
            i += Character.charCount(cp)
            val type = Character.getType(cp).toByte()
            if (type == Character.NON_SPACING_MARK || type == Character.ENCLOSING_MARK) continue
            val lower = Character.toLowerCase(cp)
            if (UnicodeScript.isWordLetterOrDigit(lower)) {
                out.add(lower)
            }
        }
        return out
    }

    private enum class Case { UPPER, LOWER, UNCASED }

    private fun firstCase(text: String): Case? {
        var i = 0
        while (i < text.length) {
            val cp = text.codePointAt(i)
            i += Character.charCount(cp)
            if (Character.isAlphabetic(cp)) {
                return when {
                    Character.isLowerCase(cp) -> Case.LOWER
                    Character.isUpperCase(cp) || Character.isTitleCase(cp) -> Case.UPPER
                    else -> Case.UNCASED
                }
            }
        }
        return null
    }

    private fun startsLowercase(word: String): Boolean {
        var i = 0
        while (i < word.length) {
            val cp = word.codePointAt(i)
            i += Character.charCount(cp)
            if (Character.isAlphabetic(cp)) return Character.isLowerCase(cp)
            if (UnicodeScript.isDecimalDigit(cp)) return false
        }
        return false
    }
}
