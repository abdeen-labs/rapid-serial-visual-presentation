package com.abdeen.strobe.engine

/**
 * Tracks quotation marks and parenthetical spans across a document so the reader
 * can show active opening marks above the current word.
 */
class EnclosingMarks private constructor(
    private val stackIndexByWord: IntArray,
    private val stacks: List<Stack>,
) {
    data class Stack(
        val marks: String,
        val isRightToLeft: Boolean,
    ) {
        val isEmpty: Boolean get() = marks.isEmpty()

        companion object {
            val EMPTY = Stack("", isRightToLeft = false)
        }
    }

    fun stackAt(index: Int): Stack =
        if (index in stackIndexByWord.indices) stacks[stackIndexByWord[index]] else Stack.EMPTY

    private enum class Kind(val isQuotation: Boolean) {
        PARENTHESIS(false),
        SQUARE_BRACKET(false),
        CORNER_BRACKET(true),
        WHITE_CORNER_BRACKET(true),
        DOUBLE_ANGLE_BRACKET(false),
        ANGLE_BRACKET(false),
        LENTICULAR_BRACKET(false),
        DOUBLE_QUOTE(true),
        SINGLE_QUOTE(true),
        GUILLEMET(true),
    }

    private enum class Role { OPEN, CLOSE, CLOSE_OR_OPEN }

    private data class OpenSpan(val kind: Kind, val mark: String, val start: Int, val order: Int)
    private data class Span(val start: Int, val end: Int, val mark: String, val isRtl: Boolean, val order: Int)

    companion object {
        const val MAX_SHOWN_DEPTH = 3
        const val MIN_SPAN_LENGTH = 3
        const val MAX_SPAN_LENGTH = 250
        const val MAX_UNPUNCTUATED_SPAN_LENGTH = 60
        private const val MAX_OPEN_DEPTH = 32

        val EMPTY = EnclosingMarks(IntArray(0), listOf(Stack.EMPTY))

        fun build(words: List<String>, chapters: List<Chapter>): EnclosingMarks {
            if (words.isEmpty()) return EMPTY
            val chapterStarts = chapters.map { it.wordIndex }.filter { it >= 0 }.sorted().distinct()
            val spans = closedSpans(words, chapterStarts).sortedWith(
                compareBy<Span>({ it.start }, { -it.end }, { it.order })
            )

            val stackIndexByWord = IntArray(words.size)
            val stacks = ArrayList<Stack>()
            stacks.add(Stack.EMPTY)
            val stackIndices = HashMap<Stack, Int>()
            stackIndices[Stack.EMPTY] = 0

            val active = ArrayList<Span>()
            var next = 0
            var current = 0

            for (idx in words.indices) {
                val beforeCount = active.size
                active.removeAll { it.end < idx }
                var changed = active.size != beforeCount
                while (next < spans.size && spans[next].start == idx) {
                    active.add(spans[next])
                    next++
                    changed = true
                }
                if (changed) {
                    val shown = active.take(MAX_SHOWN_DEPTH)
                    val stack = Stack(
                        marks = shown.joinToString("") { it.mark },
                        isRightToLeft = shown.firstOrNull()?.isRtl ?: false,
                    )
                    current = stackIndices.getOrPut(stack) {
                        stacks.add(stack)
                        stacks.lastIndex
                    }
                }
                stackIndexByWord[idx] = current
            }
            return EnclosingMarks(stackIndexByWord, stacks)
        }

        private fun closedSpans(words: List<String>, chapterStarts: List<Int>): List<Span> {
            val spans = ArrayList<Span>()
            val open = ArrayList<OpenSpan>()
            var orderCounter = 0
            var nextChapter = 0

            fun keep(span: OpenSpan, end: Int, punctuated: Boolean) {
                val length = end - span.start + 1
                val limit = if (punctuated) MAX_SPAN_LENGTH else MAX_UNPUNCTUATED_SPAN_LENGTH
                if (length < MIN_SPAN_LENGTH || length > limit) return
                val isRtl = UnicodeScript.isRtlDominant(words.subList(span.start, end + 1), sampleLimit = 32)
                spans.add(Span(span.start, end, span.mark, isRtl, span.order))
            }

            for (index in words.indices) {
                while (nextChapter < chapterStarts.size && chapterStarts[nextChapter] <= index) {
                    nextChapter++
                    open.clear()
                }
                val word = words[index]
                if (!mayHoldMarks(word)) continue

                var firstLetter = -1
                var lastLetter = -1
                for (i in word.indices) {
                    val cp = word.codePointAt(i)
                    if (UnicodeScript.isWordLetterOrDigit(cp)) {
                        if (firstLetter < 0) firstLetter = i
                        lastLetter = i
                    }
                }

                var i = 0
                while (i < word.length) {
                    val cp = word.codePointAt(i)
                    val charLen = Character.charCount(cp)
                    val isBefore = firstLetter < 0 || i < firstLetter
                    val isAfter = lastLetter >= 0 && i > lastLetter
                    val spec = classify(cp, isBefore, isAfter, word)
                    if (spec != null) {
                        val (kind, role, displayMark) = spec
                        when (role) {
                            Role.OPEN -> {
                                // Paragraph-continued quotation check
                                val last = open.lastOrNull()
                                if (kind.isQuotation && last != null && last.kind == kind &&
                                    index > 0 &&
                                    PunctuationMarks.contains(
                                        PunctuationMarks.marks(words[index - 1]),
                                        PunctuationMarks.SENTENCE_END,
                                    )
                                ) {
                                    // Keep existing open quotation alive across paragraphs
                                } else {
                                    if (open.size >= MAX_OPEN_DEPTH) open.removeAt(0)
                                    open.add(OpenSpan(kind, displayMark, index, orderCounter++))
                                }
                            }
                            Role.CLOSE -> {
                                val matchIdx = open.indexOfLast { it.kind == kind }
                                if (matchIdx >= 0) {
                                    val span = open[matchIdx]
                                    val punctuated = hasClosingPunctuation(word)
                                    keep(span, index, punctuated)
                                    while (open.size > matchIdx) open.removeAt(open.lastIndex)
                                }
                            }
                            Role.CLOSE_OR_OPEN -> {
                                val matchIdx = open.indexOfLast { it.kind == kind }
                                if (matchIdx >= 0) {
                                    val span = open[matchIdx]
                                    val punctuated = hasClosingPunctuation(word)
                                    keep(span, index, punctuated)
                                    while (open.size > matchIdx) open.removeAt(open.lastIndex)
                                } else {
                                    if (open.size >= MAX_OPEN_DEPTH) open.removeAt(0)
                                    open.add(OpenSpan(kind, displayMark, index, orderCounter++))
                                }
                            }
                        }
                    }
                    i += charLen
                }
            }
            return spans
        }

        private fun hasClosingPunctuation(word: String): Boolean {
            val marks = PunctuationMarks.marks(word)
            return PunctuationMarks.contains(marks, PunctuationMarks.SENTENCE_END) ||
                PunctuationMarks.contains(marks, PunctuationMarks.CLAUSE)
        }

        private fun mayHoldMarks(word: String): Boolean {
            for (c in word) {
                when (c) {
                    '(', ')', '[', ']', '"', '“', '”', '„', '‘', '’', '‚',
                    '«', '»', '「', '」', '『', '』', '《', '》', '〈', '〉', '【', '】' -> return true
                }
            }
            return false
        }

        private fun classify(
            cp: Int,
            isBefore: Boolean,
            isAfter: Boolean,
            word: String,
        ): Triple<Kind, Role, String>? = when (cp) {
            '('.code -> Triple(Kind.PARENTHESIS, Role.OPEN, "(")
            ')'.code -> Triple(Kind.PARENTHESIS, Role.CLOSE, "(")
            '['.code -> Triple(Kind.SQUARE_BRACKET, Role.OPEN, "[")
            ']'.code -> Triple(Kind.SQUARE_BRACKET, Role.CLOSE, "[")
            0x300C -> Triple(Kind.CORNER_BRACKET, Role.OPEN, "「")
            0x300D -> Triple(Kind.CORNER_BRACKET, Role.CLOSE, "「")
            0x300E -> Triple(Kind.WHITE_CORNER_BRACKET, Role.OPEN, "『")
            0x300F -> Triple(Kind.WHITE_CORNER_BRACKET, Role.CLOSE, "『")
            0x300A -> Triple(Kind.DOUBLE_ANGLE_BRACKET, Role.OPEN, "《")
            0x300B -> Triple(Kind.DOUBLE_ANGLE_BRACKET, Role.CLOSE, "《")
            0x3008 -> Triple(Kind.ANGLE_BRACKET, Role.OPEN, "〈")
            0x3009 -> Triple(Kind.ANGLE_BRACKET, Role.CLOSE, "〈")
            0x3010 -> Triple(Kind.LENTICULAR_BRACKET, Role.OPEN, "【")
            0x3011 -> Triple(Kind.LENTICULAR_BRACKET, Role.CLOSE, "【")
            '"'.code -> when {
                isBefore -> Triple(Kind.DOUBLE_QUOTE, Role.OPEN, "“")
                isAfter -> Triple(Kind.DOUBLE_QUOTE, Role.CLOSE_OR_OPEN, "“")
                else -> null
            }
            0x201E -> Triple(Kind.DOUBLE_QUOTE, Role.OPEN, "„")
            0x201C -> when {
                isBefore -> Triple(Kind.DOUBLE_QUOTE, Role.OPEN, "“")
                isAfter -> Triple(Kind.DOUBLE_QUOTE, Role.CLOSE, "“")
                else -> null
            }
            0x201D -> when {
                isAfter -> Triple(Kind.DOUBLE_QUOTE, Role.CLOSE, "“")
                isBefore -> Triple(Kind.DOUBLE_QUOTE, Role.OPEN, "“")
                else -> null
            }
            0x201A -> Triple(Kind.SINGLE_QUOTE, Role.OPEN, "‚")
            0x2018 -> {
                val lower = word.lowercase()
                if (isBefore && !lower.startsWith("‘em") && !lower.startsWith("‘til") &&
                    !lower.drop(1).take(1).all { it.isDigit() }
                ) {
                    Triple(Kind.SINGLE_QUOTE, Role.OPEN, "‘")
                } else null
            }
            0x2019 -> if (isAfter) Triple(Kind.SINGLE_QUOTE, Role.CLOSE, "‘") else null
            0x00AB -> when {
                isBefore -> Triple(Kind.GUILLEMET, Role.OPEN, "«")
                isAfter -> Triple(Kind.GUILLEMET, Role.CLOSE_OR_OPEN, "«")
                else -> null
            }
            0x00BB -> when {
                isBefore -> Triple(Kind.GUILLEMET, Role.OPEN, "»")
                isAfter -> Triple(Kind.GUILLEMET, Role.CLOSE, "«")
                else -> null
            }
            else -> null
        }
    }
}
