package com.abdeen.strobe.speech

import java.io.File

/**
 * Pronunciations for a document's words that Kokoro's English lexicon lacks. The lexicon
 * holds base words, so without these "makes", "questions", and every unusual name would
 * go unsaid. Each is worked out from the lexicon's own entry for its stem, else its parts,
 * else its letters, and written as one more lexicon file for sherpa-onnx.
 */
object KokoroPronunciations {
    private val PIECE = Regex("""[\p{L}\p{M}]+(?:'[\p{L}]+)?""")
    private val FIXED = mapOf("the" to "ð ə", "thee" to "ð i", "a" to "ə", "oṃ" to "ˈ O m", "om" to "ˈ O m")

    /** Writes [out] for the spoken text of [words]. It must come last: sherpa-onnx keeps a word's last entry. */
    fun write(words: Collection<String>, lexicon: File, out: File) {
        val entries = pronounce(words, lexicon)
        out.bufferedWriter().use { w ->
            for ((word, sounds) in entries) w.write("$word $sounds\n")
        }
    }

    internal fun pronounce(words: Collection<String>, lexicon: File): Map<String, String> {
        // The spelling kept for each word tells an acronym from a word.
        val spellings = HashMap<String, String>()
        for (word in words.toHashSet()) {
            for (piece in PIECE.findAll(EnglishSpokenText.spoken(word, null))) {
                spellings.merge(piece.value.lowercase(), piece.value) { a, b -> maxOf(a, b, compareBy { it.count(Char::isLowerCase) }) }
            }
        }
        val missing = HashSet(spellings.keys)
        lexicon.forEachLine { missing.remove(it.substringBefore(' ')) }

        val wanted = missing.flatMapTo(HashSet()) { stems(it).map { s -> s.stem } + splits(it).flatMap { (a, b) -> listOf(a, b) } }
        val known = HashMap<String, String>()
        lexicon.forEachLine { line ->
            val key = line.substringBefore(' ')
            if (key in wanted) known.putIfAbsent(key, line.substringAfter(' ').trim())
        }

        val isSanskrit = missing.count { w -> w.any { it in SANSKRIT_MARKS } } >= 20
        val result = LinkedHashMap<String, String>()
        for (word in missing.sorted()) {
            val spelling = spellings.getValue(word)
            // A capital on an unmarked word is a name's, such as Schopenhauer
            result[word] = fromStem(word, known) ?: spelledOut(spelling) ?: fromParts(word, known)
                ?: fromLetters(word, isSanskrit && spelling[0].isLowerCase())
        }
        result.putAll(FIXED)
        return result.filterValues { it.isNotBlank() }
    }

    // Stems

    private enum class Ending { NONE, S, D, ING, ER }
    private class Stem(val stem: String, val ending: Ending)

    private fun stems(word: String): List<Stem> {
        val out = ArrayList<Stem>()
        fun add(stem: String, ending: Ending) {
            if (stem.length < 2) return
            out.add(Stem(stem, ending))
            american(stem)?.let { out.add(Stem(it, ending)) }
        }
        add(word, Ending.NONE)
        if (word.endsWith("'s")) add(word.dropLast(2), Ending.S)
        if (word.endsWith("s") && !word.endsWith("ss")) {
            if (word.endsWith("ies")) add(word.dropLast(3) + "y", Ending.S)
            add(word.dropLast(1), Ending.S)
            if (word.endsWith("es")) add(word.dropLast(2), Ending.S)
        }
        if (word.endsWith("ied")) add(word.dropLast(3) + "y", Ending.D)
        if (word.endsWith("ed")) {
            add(word.dropLast(1), Ending.D)
            add(word.dropLast(2), Ending.D)
            undoubled(word.dropLast(2))?.let { add(it, Ending.D) }
        }
        if (word.endsWith("ing")) {
            add(word.dropLast(3), Ending.ING)
            add(word.dropLast(3) + "e", Ending.ING)
            undoubled(word.dropLast(3))?.let { add(it, Ending.ING) }
        }
        if (word.endsWith("er")) {
            add(word.dropLast(1), Ending.ER)
            add(word.dropLast(2), Ending.ER)
        }
        return out
    }

    private fun undoubled(s: String): String? =
        if (s.length > 3 && s[s.length - 1] == s[s.length - 2]) s.dropLast(1) else null

    /** The American spelling of a British word, which is how the lexicon has it. */
    private fun american(word: String): String? {
        val s = word.replace("isation", "ization").replace("yse", "yze").replace(Regex("is(e|er|ing|ed)$"), "iz$1")
            .replace(Regex("our(?=$|s$|ed$|ing$|able$|ful$|hood$|ly$|ite$)"), "or").replace(Regex("tre$"), "ter")
            .replace(Regex("ence$"), "ense")
        return s.takeIf { it != word }
    }

    private fun fromStem(word: String, known: Map<String, String>): String? {
        for (candidate in stems(word)) {
            val sounds = known[candidate.stem] ?: continue
            val last = sounds.last()
            return sounds + when (candidate.ending) {
                Ending.NONE -> ""
                Ending.S -> when (last) {
                    in "szʃʒʧʤ" -> " ᵻ z"
                    in "ptkfθ" -> " s"
                    else -> " z"
                }
                Ending.D -> when (last) {
                    in "td" -> " ᵻ d"
                    in "pkfθsʃʧ" -> " t"
                    else -> " d"
                }
                Ending.ING -> " ɪ ŋ"
                Ending.ER -> " ə ɹ"
            }
        }
        return null
    }

    // Two words written as one

    private fun splits(word: String): List<Pair<String, String>> =
        if (word.any { it in SANSKRIT_MARKS || it == '\'' }) emptyList()
        else (word.length - 4 downTo 4).map { word.take(it) to word.drop(it) }

    private fun fromParts(word: String, known: Map<String, String>): String? {
        for ((a, b) in splits(word)) {
            val first = known[a] ?: continue
            val second = known[b] ?: continue
            return "$first ${second.replace("ˈ", "ˌ").trim()}"
        }
        return null
    }

    // Letters

    private val LETTER_NAMES = mapOf(
        'a' to "A", 'b' to "b i", 'c' to "s i", 'd' to "d i", 'e' to "i", 'f' to "ɛ f", 'g' to "ʤ i", 'h' to "A ʧ",
        'i' to "I", 'j' to "ʤ A", 'k' to "k A", 'l' to "ɛ l", 'm' to "ɛ m", 'n' to "ɛ n", 'o' to "O", 'p' to "p i",
        'q' to "k j u", 'r' to "ɑ ɹ", 's' to "ɛ s", 't' to "t i", 'u' to "j u", 'v' to "v i", 'w' to "d ʌ b ə l j u",
        'x' to "ɛ k s", 'y' to "w I", 'z' to "z i",
    )

    /** An acronym (`DNA`, `IIT`) is said letter by letter. */
    private fun spelledOut(spelling: String): String? {
        val lower = spelling.lowercase()
        val isAcronym = spelling.length in 2..5 && spelling.none { it.isLowerCase() }
        if (!isAcronym && lower.any { it in "aeiouy" || it in SANSKRIT_MARKS }) return null
        return lower.map { LETTER_NAMES[it] ?: return null }.joinToString(" ").replaceAfterLast(' ', "ˈ ${lastSound(lower)}")
    }

    private fun lastSound(lower: String): String = LETTER_NAMES.getValue(lower.last()).substringAfterLast(' ')

    private const val SANSKRIT_MARKS = "āīūṛṝḷḹṃṁḥṅñṭḍṇśṣ"
    private const val VOWELS = "aeiouAIOWYɑɛɪʊʌəæɔ"

    /**
     * Reads romanized Sanskrit (IAST) by its letters, which say exactly how it sounds, and any
     * other unknown name by the same rules, since plain spellings of Indian names follow them.
     */
    internal fun fromLetters(word: String, isSanskrit: Boolean): String {
        if (word.endsWith("'s")) return fromLetters(word.dropLast(2), isSanskrit) + " z"
        val marked = word.any { it in SANSKRIT_MARKS }
        val sounds = ArrayList<String>()
        val isLong = ArrayList<Boolean>()
        fun add(sound: String, long: Boolean = false) {
            for (s in sound.split(' ')) {
                sounds.add(s)
                isLong.add(long)
            }
        }
        var i = 0
        while (i < word.length) {
            val rest = word.substring(i)
            val next = rest.getOrNull(1)
            var used = 1
            fun pair(vararg p: String) = p.any { rest.startsWith(it) }.also { if (it) used = 2 }
            when {
                pair("ai") -> add(if (marked) "I" else "A", true)
                pair("au") -> add("W", true)
                pair("ee") -> add("i", true)
                pair("oo") -> add("u", true)
                pair("ou") -> add("W", true)
                pair("jñ") -> add("ɡ j")
                pair("ch", "ch") -> add("ʧ")
                pair("sh") -> add("ʃ")
                pair("ph") -> add(if (marked || isSanskrit) "p" else "f")
                pair("th", "ṭh") -> add(if (marked || isSanskrit) "t" else "θ")
                pair("dh", "ḍh") -> add("d")
                pair("bh") -> add("b")
                pair("gh") -> add("ɡ")
                pair("kh") -> add("k")
                pair("jh") -> add("ʤ")
                pair("ck") -> add("k")
                pair("qu") -> add("k w")
                else -> when (val c = rest[0]) {
                    'ā' -> add("ɑ", true)
                    'a' -> add("ə")
                    'ī' -> add("i", true)
                    'i' -> add("ɪ")
                    'ū' -> add("u", true)
                    'u' -> add("ʊ")
                    'e' -> if (marked || isSanskrit) add("A", true) else if (next != null) add("ɛ")
                    'o' -> add("O", true)
                    'ṛ', 'ṝ' -> add("ɹ ɪ")
                    'ḷ', 'ḹ' -> add("l ɹ ɪ")
                    'ś', 'ṣ' -> add("ʃ")
                    'c' -> add(
                        when {
                            next != null && next in "aāiīuūeoṛ" && (marked || isSanskrit) -> "ʧ"
                            marked && next == 'c' -> "ʧ"
                            next != null && next in "eiy" -> "s"
                            else -> "k"
                        }
                    )
                    'g' -> add("ɡ")
                    'j' -> add("ʤ")
                    'y' -> if (next == null || next !in "aeiouāīū") add("i") else add("j")
                    'r' -> add("ɹ")
                    'x' -> add("k s")
                    'q' -> add("k")
                    'ñ', 'ṇ' -> add("n")
                    'ṅ' -> add("ŋ")
                    'ṃ', 'ṁ' -> add(if (next != null && next in "kgh") "ŋ" else if (next == null || next in "pbm") "m" else "n")
                    'ṭ' -> add("t")
                    'ḍ' -> add("d")
                    'ḥ' -> add("h")
                    in 'a'..'z' -> add(c.toString())
                    'é', 'è', 'ê', 'ë' -> add("A", true)
                    'á', 'à', 'â', 'ä', 'å' -> add("ɑ", true)
                    'ó', 'ò', 'ô', 'ö', 'ø' -> add("O", true)
                    'í', 'î', 'ï' -> add("i", true)
                    'ú', 'ü', 'û' -> add("u", true)
                    else -> Unit
                }
            }
            i += used
        }
        // A doubled consonant is one sound
        for (k in sounds.lastIndex downTo 1) {
            if (sounds[k] == sounds[k - 1] && sounds[k] !in VOWELS) {
                sounds.removeAt(k)
                isLong.removeAt(k)
            }
        }
        // Stress the last heavy syllable before the final one, else the first
        val vowels = sounds.indices.filter { sounds[it] in VOWELS }
        if (vowels.isEmpty()) return sounds.joinToString(" ")
        val stressed = vowels.dropLast(1).lastOrNull { v ->
            isLong[v] || vowels.first { it > v } - v > 2
        } ?: vowels.first()
        if (sounds[stressed] == "ə") sounds[stressed] = "ʌ"
        sounds.add(stressed, "ˈ")
        return sounds.joinToString(" ")
    }
}
