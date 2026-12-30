package com.abdeen.strobe.speech

import com.abdeen.strobe.engine.BlockEnds
import com.abdeen.strobe.engine.PunctuationMarks
import com.abdeen.strobe.engine.SentenceBreak
import com.abdeen.strobe.engine.UnicodeScript

data class SpeechWordSpan(
    val wordIndex: Int,
    val utf8Start: Int,
    val utf8End: Int,
)

data class SpeechScript(
    val text: String,
    val wordSpans: List<SpeechWordSpan>,
)

data class SpeechChunk(
    val startWordIndex: Int,
    val endWordIndexExclusive: Int,
    val script: SpeechScript,
    val endsWithSentenceBreak: Boolean,
)

object SpeechScriptBuilder {
    fun build(
        words: List<String>,
        start: Int,
        endExclusive: Int,
        blockEnds: BlockEnds,
        speak: (word: String, next: String?) -> String = { word, _ -> word },
    ): SpeechScript {
        val sb = StringBuilder()
        val spans = ArrayList<SpeechWordSpan>(endExclusive - start)
        var byteOffset = 0

        for (idx in start until endExclusive) {
            val raw = words[idx]
            val spoken = speak(formatWordForSpeech(raw, blockEnds.pauseAfter(idx, words)), words.getOrNull(idx + 1))
            val needSpace = sb.isNotEmpty() && spoken.isNotEmpty() && !UnicodeScript.containsCjk(spoken) &&
                !UnicodeScript.containsCjk(sb.substring(maxOf(0, sb.length - 1)))
            if (needSpace) {
                sb.append(' ')
                byteOffset += 1
            }
            val startByte = byteOffset
            sb.append(spoken)
            byteOffset += spoken.toByteArray(Charsets.UTF_8).size
            spans.add(SpeechWordSpan(idx, startByte, byteOffset))
        }
        return SpeechScript(sb.toString(), spans)
    }

    private fun formatWordForSpeech(word: String, blockEnd: BlockEnds.Kind?): String {
        var s = word.replace('—', ',').replace('–', '-')
        if (blockEnd != null) {
            val marks = PunctuationMarks.marks(s)
            val hasPause = PunctuationMarks.contains(marks, PunctuationMarks.SENTENCE_END) ||
                PunctuationMarks.contains(marks, PunctuationMarks.CLAUSE)
            if (!hasPause) {
                s += if (blockEnd == BlockEnds.Kind.BLOCK) "." else ","
            }
        }
        return s
    }
}

object SpeechChunker {
    private const val MAX_SENTENCE_WORDS = 40
    private const val MAX_SENTENCE_CHARS = 250
    private const val CLAUSE_SPLIT_WORDS = 24
    private const val CLAUSE_SPLIT_CHARS = 160

    fun chunk(
        words: List<String>,
        startIndex: Int,
        limitExclusive: Int,
        blockEnds: BlockEnds,
        enableSentenceBreaks: Boolean,
        chapterStarts: Set<Int> = emptySet(),
        speak: (word: String, next: String?) -> String = { word, _ -> word },
    ): Sequence<SpeechChunk> = sequence {
        var cursor = startIndex
        val stopAt = limitExclusive.coerceAtMost(words.size)

        while (cursor < stopAt) {
            var end = cursor
            var chars = 0
            var lastClauseEnd = -1
            var sentenceBreakAfter = false

            while (end < stopAt) {
                val w = words[end]
                chars += w.length + 1
                val count = end - cursor + 1
                val isBlockEnd = blockEnds.pauseAfter(end, words) == BlockEnds.Kind.BLOCK || end + 1 in chapterStarts
                val isSentenceEnd = SentenceBreak.endsSentence(end, words)
                val isClause = PunctuationMarks.contains(PunctuationMarks.marks(w), PunctuationMarks.CLAUSE) ||
                    blockEnds.pauseAfter(end, words) == BlockEnds.Kind.CELL

                if (isClause && count >= 6) lastClauseEnd = end + 1

                if (isSentenceEnd || isBlockEnd) {
                    end++
                    sentenceBreakAfter = enableSentenceBreaks && end < stopAt
                    break
                }
                if ((count >= MAX_SENTENCE_WORDS || chars >= MAX_SENTENCE_CHARS) && lastClauseEnd > cursor) {
                    end = lastClauseEnd
                    break
                }
                if ((count >= CLAUSE_SPLIT_WORDS || chars >= CLAUSE_SPLIT_CHARS) && isClause) {
                    end++
                    break
                }
                if (count >= MAX_SENTENCE_WORDS || chars >= MAX_SENTENCE_CHARS) {
                    end++
                    break
                }
                end++
            }
            if (end <= cursor) end = cursor + 1
            val script = SpeechScriptBuilder.build(words, cursor, end, blockEnds, speak)
            yield(SpeechChunk(cursor, end, script, sentenceBreakAfter))
            cursor = end
        }
    }
}
