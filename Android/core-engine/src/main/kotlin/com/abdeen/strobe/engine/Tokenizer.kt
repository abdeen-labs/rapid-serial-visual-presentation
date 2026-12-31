package com.abdeen.strobe.engine

import java.text.BreakIterator
import java.util.Locale

/**
 * Pure Kotlin tokenizer ported from Strobe's Tokenizer.swift:
 * - removes soft hyphens and normalizes non-breaking hyphens
 * - merges line-break hyphenations (keeping suspended hyphens like "pre- and post-war")
 * - splits words joined by em dash / horizontal bar / "--" (keeping dash on first word)
 * - joins year+era ("2000 BCE", "44 B.C.", "AD 79") and 12-hour time+meridiem ("10:30 PM", "5 p.m.")
 * - segments CJK text via Android/JVM ICU BreakIterator, attaching trailing punctuation
 */
object Tokenizer {
    private val SUSPENDED_JOINERS = setOf("and", "or", "nor", "to", "and/or", "und", "oder")

    private val POST_YEAR_ERAS = setOf("BCE", "CE", "BC", "AD", "B.C.", "A.D.", "B.C.E.", "C.E.")
    private val PRE_YEAR_ERAS = setOf("AD", "BC", "BCE", "CE", "A.D.", "B.C.", "B.C.E.", "C.E.")
    private val MERIDIEMS = setOf("AM", "PM", "A.M.", "P.M.", "a.m.", "p.m.")

    private val YEAR_REGEX = Regex("""^\d{1,5}(?:[.,;:)”"’\]]+)?$""")
    private val BARE_YEAR_REGEX = Regex("""^\d{1,5}$""")
    private val TIME_12H_REGEX = Regex("""^(?:1[0-2]|0?[1-9])(?::[0-5]\d)?$""")

    fun tokenize(text: String): List<String> {
        val out = ArrayList<String>()
        val carry = ArrayDeque<String>()
        appendTokenizedText(text, out, carry, startsBlock = true)
        while (carry.isNotEmpty()) out.add(carry.removeFirst())
        return out
    }

    /**
     * Appends tokenized words from [text] into [out], tracking cross-call line-break
     * hyphen carry state. Setting [startsBlock] = true prevents unit joins across
     * paragraph or EPUB block boundaries.
     */
    fun appendTokenizedText(
        text: String,
        out: MutableList<String>,
        carry: ArrayDeque<String>,
        startsBlock: Boolean = false,
    ) {
        if (text.isEmpty()) return
        val normalized = normalizeHyphensAndSpaces(text)
        val rawTokens = splitMixedScript(normalized)
        if (rawTokens.isEmpty()) return

        val joinedBoundary = !startsBlock && carry.isEmpty()
        val pending = ArrayList<String>(rawTokens.size + 1)

        // Merge words broken at a line's end, here or in the text before
        var fragment = carry.removeFirstOrNull()
        for (token in rawTokens) {
            val whole = when {
                fragment == null -> token
                shouldMergeLineBreakHyphen(fragment, token) -> mergeHyphenated(fragment, token)
                else -> {
                    pending.add(fragment)
                    token
                }
            }
            fragment = if (endsWithLineBreakHyphen(whole)) whole else null
            if (fragment == null) pending.add(whole)
        }
        fragment?.let { carry.addLast(it) }

        // Split fused dashes (`elements—stone` -> `elements—`, `stone`)
        val dashSplit = ArrayList<String>(pending.size)
        for (tok in pending) {
            splitOnDashes(tok, dashSplit)
        }

        // Join number units (`2000 BCE`, `44 B.C.`, `AD 79`, `10:30 PM`, `5 p.m.`)
        var i = 0
        while (i < dashSplit.size) {
            val current = dashSplit[i]
            // Check carry from last word inside same block
            if (i == 0 && joinedBoundary && out.isNotEmpty() && canJoinUnit(out.last(), current)) {
                out[out.lastIndex] = "${out.last()} $current"
                i++
                continue
            }
            if (i + 1 < dashSplit.size && canJoinUnit(current, dashSplit[i + 1])) {
                out.add("$current ${dashSplit[i + 1]}")
                i += 2
                continue
            }
            // A stray mark belongs to the word before it
            if (current.none { it.isLetterOrDigit() } && out.isNotEmpty() && (i > 0 || joinedBoundary)) {
                out[out.lastIndex] = out.last() + current
            } else {
                out.add(current)
            }
            i++
        }
    }

    private fun normalizeHyphensAndSpaces(input: String): String {
        val sb = StringBuilder(input.length)
        var i = 0
        while (i < input.length) {
            when (val ch = input[i]) {
                '\u00AD' -> Unit // soft hyphen removed
                '\u2010', '\u2011' -> sb.append('-') // typographic and non-breaking hyphens normalized
                '\u00A0', '\u2007', '\u202F' -> sb.append(' ')
                '\u200B', '\uFEFF' -> Unit
                else -> sb.append(ch)
            }
            i++
        }
        return sb.toString()
    }

    private fun splitMixedScript(text: String): List<String> {
        val result = ArrayList<String>()
        val chunks = text.split(Regex("""\s+"""))
        for (chunk in chunks) {
            if (chunk.isEmpty()) continue
            if (!UnicodeScript.containsCjk(chunk)) {
                result.add(chunk)
                continue
            }
            val buf = StringBuilder()
            var inCjk = false
            var idx = 0
            while (idx < chunk.length) {
                val cp = chunk.codePointAt(idx)
                val charCount = Character.charCount(cp)
                val isCjk = UnicodeScript.isCjkCodePoint(cp)
                val isPunct = UnicodeScript.isPunctuationCodePoint(cp)
                if (buf.isEmpty()) {
                    inCjk = isCjk
                    buf.appendCodePoint(cp)
                } else if (isPunct && inCjk) {
                    buf.appendCodePoint(cp)
                } else if (isCjk != inCjk && !isPunct) {
                    flushBuffer(buf.toString(), inCjk, result)
                    buf.setLength(0)
                    inCjk = isCjk
                    buf.appendCodePoint(cp)
                } else {
                    buf.appendCodePoint(cp)
                }
                idx += charCount
            }
            if (buf.isNotEmpty()) {
                flushBuffer(buf.toString(), inCjk, result)
            }
        }
        return result
    }

    private fun flushBuffer(segment: String, isCjk: Boolean, out: MutableList<String>) {
        if (!isCjk) {
            if (segment.isNotBlank()) out.add(segment)
            return
        }
        val locale = detectCjkLocale(segment)
        val breaker = BreakIterator.getWordInstance(locale)
        breaker.setText(segment)
        var start = breaker.first()
        var end = breaker.next()
        while (end != BreakIterator.DONE) {
            val part = segment.substring(start, end).trim()
            if (part.isNotEmpty()) {
                val allPunct = part.codePoints().allMatch {
                    UnicodeScript.isPunctuationCodePoint(it) || it in 0x3000..0x303F || it in 0xFF01..0xFF0F
                }
                if (allPunct && out.isNotEmpty()) {
                    out[out.lastIndex] = out.last() + part
                } else {
                    out.add(part)
                }
            }
            start = end
            end = breaker.next()
        }
    }

    private fun detectCjkLocale(text: String): Locale {
        var i = 0
        while (i < text.length) {
            val cp = text.codePointAt(i)
            if (cp in 0x3040..0x30FF) return Locale.JAPANESE
            if (cp in 0xAC00..0xD7AF || cp in 0x1100..0x11FF) return Locale.KOREAN
            i += Character.charCount(cp)
        }
        return Locale.SIMPLIFIED_CHINESE
    }

    private fun endsWithLineBreakHyphen(token: String): Boolean {
        if (token.length < 2) return false
        return token.endsWith('-') && !token.endsWith("--") && token.any { it.isLetter() }
    }

    private fun shouldMergeLineBreakHyphen(prev: String, next: String): Boolean {
        if (!endsWithLineBreakHyphen(prev)) return false
        val strippedNext = next.trimStart('(', '[', '"', '“', '\'', '‘').lowercase()
        val bareNext = strippedNext.trimEnd(',', ';', ':', '.', '!', '?', ')', ']', '"', '”', '\'', '’')
        if (bareNext in SUSPENDED_JOINERS) return false
        val firstChar = bareNext.firstOrNull() ?: return false
        return firstChar.isLetter() && Character.isLowerCase(firstChar)
    }

    private fun mergeHyphenated(prev: String, next: String): String {
        val stem = prev.dropLast(1)
        val lowerStem = stem.trimStart('(', '[', '"', '“', '\'').lowercase()
        return if (lowerStem in COMPOUND_PREFIXES || lowerStem.substringAfterLast('-', "") in COMPOUND_JOINERS) {
            "$stem-$next"
        } else {
            "$stem$next"
        }
    }

    // Only prefixes that are rarely a syllable of a longer word: "re-" and "in-" usually are (re-sult, in-ter).
    private val COMPOUND_PREFIXES = setOf("self", "half", "well")
    private val COMPOUND_JOINERS = setOf("a", "an", "and", "at", "by", "for", "in", "of", "on", "or", "the", "to")

    private fun splitOnDashes(token: String, out: MutableList<String>) {
        // Fast path: most tokens have no em dash, horizontal bar, or `--`.
        if (!token.contains('\u2014') && !token.contains('\u2015') && !token.contains("--") &&
            !token.contains('\u2E3A') && !token.contains('\u2E3B')
        ) {
            out.add(token)
            return
        }
        val sb = StringBuilder()
        var i = 0
        var hasWordChar = false
        while (i < token.length) {
            val ch = token[i]
            val isEmDash = ch == '\u2014' || ch == '\u2015' || ch == '\u2E3A' || ch == '\u2E3B'
            val isDoubleHyphen = ch == '-' && i + 1 < token.length && token[i + 1] == '-'
            if ((isEmDash || isDoubleHyphen) && hasWordChar) {
                var end = i
                while (end < token.length && (token[end] == '-' || token[end] == '\u2014' ||
                        token[end] == '\u2015' || token[end] == '\u2E3A' || token[end] == '\u2E3B')
                ) {
                    end++
                }
                if (end < token.length && token.substring(end).any { it.isLetterOrDigit() }) {
                    sb.append(token, i, end)
                    out.add(sb.toString())
                    sb.setLength(0)
                    hasWordChar = false
                    i = end
                    continue
                }
                sb.append(token, i, end)
                i = end
                continue
            }
            sb.append(ch)
            if (ch.isLetterOrDigit()) hasWordChar = true
            i++
        }
        if (sb.isNotEmpty()) out.add(sb.toString())
    }

    private fun canJoinUnit(first: String, second: String): Boolean {
        if (first.isEmpty() || second.isEmpty()) return false
        // Reject currency/hash/percent prefixes like "$200", "#5", "50%"
        val f0 = first[0]
        if (f0 == '$' || f0 == '€' || f0 == '£' || f0 == '#' || first.contains('%')) return false

        val cleanSecond = stripTrailingPunct(second)
        // Pattern 1: year + era ("2000 BCE", "44 B.C.", "100 CE")
        if (BARE_YEAR_REGEX.matches(first) && cleanSecond in POST_YEAR_ERAS) return true
        // Pattern 2: era + year ("AD 79", "B.C. 44")
        if (first in PRE_YEAR_ERAS && YEAR_REGEX.matches(second)) return true
        // Pattern 3: 12-hour time + meridiem ("10:30 PM", "5 p.m.")
        if (TIME_12H_REGEX.matches(first) && cleanSecond in MERIDIEMS) return true
        return false
    }

    private fun stripTrailingPunct(s: String): String {
        var end = s.length
        while (end > 0) {
            val ch = s[end - 1]
            if (ch == ',' || ch == ';' || ch == ':' || ch == ')' || ch == ']' || ch == '}' ||
                ch == '"' || ch == '”' || ch == '’' || ch == '!' || ch == '?'
            ) {
                end--
            } else {
                break
            }
        }
        return if (end == s.length) s else s.substring(0, end)
    }
}
