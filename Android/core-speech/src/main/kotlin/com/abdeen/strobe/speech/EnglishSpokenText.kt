package com.abdeen.strobe.speech

import java.text.Normalizer

/**
 * Writes a displayed word the way Kokoro's lexicon can read it. sherpa-onnx drops,
 * without a sound, any word it doesn't find: digits, a word touching a quote or a
 * bracket, and one with a typographic apostrophe.
 */
object EnglishSpokenText {
    private val WEB_ADDRESS = Regex("""^(?:https?://)?((?:[\w-]+\.)+[a-zA-Z]{2,})(?:/\S*)?$""")
    private val MONEY = Regex("""([$€£])(\d[\d,]*(?:\.\d+)?)""")
    private val ORDINAL = Regex("""(\d+)(?:st|nd|rd|th)\b""")
    private val DECADE = Regex("""(\d+0)s\b""")
    private val CLOCK = Regex("""\b(\d{1,2}):([0-5]\d)\b""")
    private val NUMBER = Regex("""\d+(?:,\d{3})*(?:\.\d+)*""")
    private val ROMAN = Regex("""^(?=..)(X{0,3})(IX|IV|V?I{0,3})$""")
    private val CURRENCY = mapOf("$" to "dollars", "€" to "euros", "£" to "pounds")

    /** [next] is the word after, which decides how "the" is said. Empty when there is nothing to say. */
    fun spoken(word: String, next: String?): String {
        var s = Normalizer.normalize(word, Normalizer.Form.NFC)
            .replace('’', '\'').replace('‘', '\'').replace('‐', '-').replace('‑', '-')
        val end = s.takeLastWhile { !it.isLetterOrDigit() && it != '%' }.filter { it in ".,;:!?…—" }.take(1)
            .replace('—', ',')
        s = s.trim { !it.isLetterOrDigit() && it !in "$€£%&+=" }
        if (s.equals("the", ignoreCase = true) && end.isEmpty() && next != null && startsWithVowel(next)) return "thee"

        WEB_ADDRESS.find(s)?.let { s = it.groupValues[1].replace(".", " dot ") }
        if (ROMAN.matches(s)) s = romanValue(s).toString()
        s = s.replace(Regex("""(?<=\d)[–—-](?=\d)"""), " to ")
            .replace(MONEY) { "${number(it.groupValues[2])} ${CURRENCY[it.groupValues[1]]}" }
            .replace(CLOCK) { m ->
                val minutes = m.groupValues[2].toInt()
                val tail = if (minutes == 0) "o'clock" else (if (minutes < 10) "oh " else "") + cardinal(minutes.toLong())
                "${cardinal(m.groupValues[1].toLong())} $tail"
            }
            .replace(ORDINAL) { ordinal(it.groupValues[1]) }
            .replace(DECADE) { plural(number(it.groupValues[1])) }
            .replace(NUMBER) { " ${number(it.value)} " }
            .replace("%", " percent").replace("&", " and ").replace("+", " plus ").replace("=", " equals ")

        val out = StringBuilder()
        for (ch in s) {
            when {
                isSpeakable(ch) || ch == '\'' -> out.append(ch)
                ch in "—–;:,…" -> out.append(", ")
                else -> out.append(' ')
            }
        }
        val text = out.toString().split(' ').map { part -> part.trim('\'') }.filter { it.isNotEmpty() && it != "," }
            .joinToString(" ").replace(" ,", ",")
        return if (text.isEmpty()) "" else text + end
    }

    /** Letters the voice has sounds for: Latin with its marks, and Greek aside, nothing else. */
    private fun isSpeakable(ch: Char): Boolean =
        (ch.isLetter() && (ch.code < 0x250 || ch.code in 0x1E00..0x1EFF)) || ch.code in 0x300..0x36F

    private fun startsWithVowel(word: String): Boolean {
        val bare = Normalizer.normalize(word.trimStart { !it.isLetterOrDigit() }, Normalizer.Form.NFD).lowercase()
        if (bare.startsWith("one") || bare.startsWith("uni") || bare.startsWith("use") || bare.startsWith("eu")) return false
        return bare.firstOrNull()?.let { it in "aeiou8" } == true || bare.startsWith("hour") || bare.startsWith("honest")
    }

    private fun romanValue(s: String): Int {
        val values = s.map { mapOf('I' to 1, 'V' to 5, 'X' to 10).getValue(it) }
        return values.indices.sumOf { i -> if (i + 1 < values.size && values[i] < values[i + 1]) -values[i] else values[i] }
    }

    private val ONES = ("zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen " +
        "fifteen sixteen seventeen eighteen nineteen").split(' ')
    private val TENS = "x x twenty thirty forty fifty sixty seventy eighty ninety".split(' ')
    private val SCALES = listOf(1_000_000_000_000L to "trillion", 1_000_000_000L to "billion", 1_000_000L to "million", 1_000L to "thousand")
    private val ORDINALS = mapOf(
        "one" to "first", "two" to "second", "three" to "third", "five" to "fifth",
        "eight" to "eighth", "nine" to "ninth", "twelve" to "twelfth",
    )

    /** `1,250`, `2.47`, a verse such as `1.2.1`, or a year such as `2023`. */
    private fun number(text: String): String {
        val parts = text.replace(",", "").split('.')
        val whole = parts[0]
        if (parts.size == 1) return if (',' !in text) integer(whole) else cardinalOrDigits(whole)
        if (parts.size == 2) return "${cardinalOrDigits(whole)} point ${digits(parts[1])}"
        return parts.joinToString(" point ") { cardinalOrDigits(it) }
    }

    private fun integer(digits: String): String {
        val n = digits.toIntOrNull()
        if (digits.length == 4 && n != null && n in 1100..2099 && n !in 2000..2009) {
            val rest = n % 100
            val tail = when {
                rest == 0 -> "hundred"
                rest < 10 -> "oh ${ONES[rest]}"
                else -> cardinal(rest.toLong())
            }
            return "${cardinal((n / 100).toLong())} $tail"
        }
        return cardinalOrDigits(digits)
    }

    private fun digits(text: String): String = text.map { ONES.getOrElse(Character.digit(it, 10)) { "" } }.joinToString(" ")

    private fun cardinalOrDigits(text: String): String =
        if (text.length > 15 || (text.length > 1 && text[0] == '0')) digits(text) else cardinal(text.toLong())

    private fun cardinal(n: Long): String {
        for ((size, name) in SCALES) {
            if (n >= size) return "${cardinal(n / size)} $name" + if (n % size == 0L) "" else " ${cardinal(n % size)}"
        }
        return when {
            n >= 100 -> "${ONES[(n / 100).toInt()]} hundred" + if (n % 100 == 0L) "" else " ${cardinal(n % 100)}"
            n >= 20 -> TENS[(n / 10).toInt()] + if (n % 10 == 0L) "" else " ${ONES[(n % 10).toInt()]}"
            else -> ONES[n.toInt()]
        }
    }

    private fun ordinal(digits: String): String {
        val words = cardinalOrDigits(digits)
        val last = words.substringAfterLast(' ')
        val said = ORDINALS[last] ?: if (last.endsWith("y")) last.dropLast(1) + "ieth" else last + "th"
        return words.dropLast(last.length) + said
    }

    private fun plural(words: String): String = if (words.endsWith("y")) words.dropLast(1) + "ies" else words + "s"
}
