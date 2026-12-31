package com.abdeen.strobe.engine

/**
 * Pure Kotlin cognitive complexity scorer (0.0..1.0) replacing Apple's NLTagger.
 * Combines common-word frequency tiers, length, digits/mixed-case,
 * sentence-internal capitalization (proper-noun heuristic), and CJK length scaling.
 */
object WordComplexityAnalyzer {
    private val ULTRA_COMMON = setOf(
        "the", "be", "to", "of", "and", "a", "in", "that", "have", "i", "it", "for", "not", "on",
        "with", "he", "as", "you", "do", "at", "this", "but", "his", "by", "from", "they", "we",
        "say", "her", "she", "or", "an", "will", "my", "one", "all", "would", "there", "their",
        "what", "so", "up", "out", "if", "about", "who", "get", "which", "go", "me", "is", "are",
        "was", "were", "been", "has", "had", "did", "can", "am", "no", "yes", "him", "them", "us",
        "our", "your", "its", "may", "into", "than", "then", "also", "very", "just", "only", "now",
    )

    private val COMMON_WORDS = setOf(
        "when", "make", "like", "time", "know", "take", "people", "year", "good", "some", "could",
        "see", "other", "look", "come", "think", "back", "after", "use", "two", "how", "work",
        "first", "well", "way", "even", "new", "want", "because", "any", "these", "give", "day",
        "most", "find", "here", "thing", "many", "long", "great", "little", "own", "still", "try",
        "last", "ask", "need", "too", "feel", "three", "state", "never", "become", "between",
        "high", "really", "something", "another", "much", "family", "leave", "put", "old", "while",
        "mean", "keep", "let", "same", "big", "group", "begin", "seem", "country", "help", "talk",
        "where", "turn", "problem", "every", "start", "hand", "might", "show", "part", "against",
        "place", "over", "such", "again", "few", "case", "week", "each", "right", "must", "home",
        "under", "water", "room", "write", "mother", "area", "money", "story", "young", "fact",
        "month", "different", "lot", "study", "book", "eye", "job", "word", "though", "issue",
        "side", "kind", "four", "head", "far", "black", "both", "house", "since", "provide",
        "service", "around", "friend", "father", "sit", "away", "until", "power", "hour", "game",
        "often", "yet", "line", "end", "among", "ever", "stand", "bad", "lose", "however", "member",
        "pay", "law", "meet", "car", "city", "almost", "include", "continue", "set", "later",
        "name", "five", "once", "white", "least", "learn", "real", "change", "team", "minute",
        "best", "several", "idea", "kid", "body", "nothing", "ago", "lead", "social", "understand",
        "whether", "watch", "together", "follow", "parent", "stop", "face", "anything", "create",
        "public", "already", "speak", "others", "read", "level", "allow", "add", "office", "spend",
        "door", "health", "person", "art", "sure", "war", "history", "party", "within", "grow",
        "result", "open", "morning", "walk", "reason", "low", "win", "research", "girl", "guy",
        "early", "food", "before", "moment", "himself", "air", "teacher", "force", "offer", "enough",
        "across", "although", "remember", "foot", "second", "boy", "maybe", "toward", "able",
        "age", "everything", "love", "process", "music", "consider", "appear", "actually", "buy",
        "probably", "human", "wait", "serve", "market", "die", "send", "expect", "sense", "build",
        "stay", "fall", "cut", "reach", "kill", "remain", "suggest", "raise", "pass", "sell",
        "require", "report", "decide", "pull", "return", "explain", "hope", "develop", "carry",
        "break", "receive", "agree", "support", "hit", "produce", "eat", "cover", "catch", "draw",
        "choose", "cause", "point", "listen", "realize", "place", "close", "life", "world", "school",
        "night", "number", "point", "small", "large", "next", "down", "more", "should", "through",
    )

    private val COMPLEX_SUFFIXES = listOf(
        "tion", "sion", "ment", "ness", "ity", "ance", "ence", "ology", "ography", "ism",
        "istic", "ization", "isation", "eous", "ious", "ible", "able", "ward", "esque",
    )

    fun analyzeComplexity(words: List<String>): FloatArray {
        if (words.isEmpty()) return FloatArray(0)
        val out = FloatArray(words.size)
        var afterSentenceEnd = true
        for (i in words.indices) {
            val w = words[i]
            out[i] = scoreWord(w, afterSentenceEnd)
            afterSentenceEnd = PunctuationMarks.contains(PunctuationMarks.marks(w), PunctuationMarks.SENTENCE_END)
        }
        return out
    }

    private fun scoreWord(word: String, afterSentenceEnd: Boolean): Float {
        if (word.isEmpty()) return 0.5f

        val stripped = word.trim { !UnicodeScript.isWordLetterOrDigit(it.code) }
        if (stripped.isEmpty()) return 0.2f

        if (UnicodeScript.containsCjk(stripped)) {
            val len = UnicodeScript.codePointCount(stripped)
            return when {
                len <= 1 -> 0.30f
                len == 2 -> 0.48f
                len == 3 -> 0.65f
                else -> 0.80f
            }
        }

        val lower = stripped.lowercase()
        var score = when {
            lower in ULTRA_COMMON -> 0.14f
            lower in COMMON_WORDS -> 0.34f
            else -> 0.54f
        }

        // Length scaling
        val len = lower.length
        score += when {
            len <= 2 -> -0.10f
            len <= 4 -> -0.04f
            len <= 6 -> 0.0f
            len <= 9 -> 0.10f
            len <= 12 -> 0.20f
            else -> 0.30f
        }

        // Digits or mixed internal case (URLs, chemical names, code identifiers, numbers)
        val hasDigit = stripped.any { it.isDigit() }
        val hasInternalUpper = stripped.drop(1).any { it.isUpperCase() }
        if (hasDigit) score += 0.18f
        if (hasInternalUpper && !Acronym.isWrittenInCapitals(stripped)) score += 0.12f

        // Proper noun proxy: capitalized mid-sentence
        if (!afterSentenceEnd && stripped[0].isUpperCase()) {
            score += 0.14f
        }

        // Polysyllabic / derivational suffix bump for unfamiliar words
        if (lower !in ULTRA_COMMON && lower !in COMMON_WORDS && COMPLEX_SUFFIXES.any { lower.endsWith(it) }) {
            score += 0.08f
        }

        return score.coerceIn(0.0f, 1.0f)
    }
}
