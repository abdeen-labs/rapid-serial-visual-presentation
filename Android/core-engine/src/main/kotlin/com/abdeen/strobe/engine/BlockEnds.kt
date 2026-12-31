package com.abdeen.strobe.engine

import java.io.ByteArrayOutputStream

/**
 * Records indices where paragraphs, headings, list items, or table cells end.
 * Compatible byte-for-byte with Strobe iOS LEB128 delta-varint storage.
 */
data class BlockEnds(private val kinds: Map<Int, Kind> = emptyMap()) {
    enum class Kind(val raw: Int) {
        BLOCK(0),
        CELL(1);

        val marks: Int
            get() = when (this) {
                BLOCK -> PunctuationMarks.SENTENCE_END
                CELL -> PunctuationMarks.CLAUSE
            }
    }

    val isEmpty: Boolean get() = kinds.isEmpty()
    val size: Int get() = kinds.size
    val entries: List<Pair<Int, Kind>> get() = kinds.entries.sortedBy { it.key }.map { it.key to it.value }
    val lastIndex: Int? get() = kinds.keys.maxOrNull()

    fun kindAt(index: Int): Kind? = kinds[index]

    fun droppingEnds(beforeChapterStarts: Collection<Int>): BlockEnds {
        if (kinds.isEmpty() || beforeChapterStarts.isEmpty()) return this
        val copy = kinds.toMutableMap()
        for (start in beforeChapterStarts) {
            copy.remove(start - 1)
        }
        return BlockEnds(copy)
    }

    fun pauseAfter(index: Int, words: List<String>): Kind? {
        val kind = kinds[index] ?: return null
        if (kind == Kind.BLOCK && index + 1 in words.indices && startsLowercase(words[index + 1])) {
            return null
        }
        return kind
    }

    class Builder {
        private val map = HashMap<Int, Kind>()
        fun mark(index: Int, kind: Kind) {
            if (index < 0) return
            if (map[index] == Kind.BLOCK) return
            map[index] = kind
        }
        fun build(): BlockEnds = if (map.isEmpty()) NONE else BlockEnds(HashMap(map))
    }

    companion object {
        val NONE = BlockEnds()

        private fun startsLowercase(word: String): Boolean {
            var i = 0
            while (i < word.length) {
                val cp = word.codePointAt(i)
                i += Character.charCount(cp)
                if (cp < 0x80) {
                    if (cp in 'a'.code..'z'.code) return true
                    if (cp in 'A'.code..'Z'.code || cp in '0'.code..'9'.code) return false
                } else if (Character.isLetterOrDigit(cp)) {
                    return Character.isLowerCase(cp)
                }
            }
            return false
        }
    }
}

object BlockEndStorage {
    fun encode(ends: BlockEnds): ByteArray? {
        if (ends.isEmpty) return null
        val out = ByteArrayOutputStream(ends.size * 2)
        var previous = -1
        for ((index, kind) in ends.entries) {
            var value = ((index - previous).toLong() shl 1) or kind.raw.toLong()
            previous = index
            do {
                var byte = (value and 0x7FL).toInt()
                value = value ushr 7
                if (value != 0L) byte = byte or 0x80
                out.write(byte)
            } while (value != 0L)
        }
        return out.toByteArray()
    }

    fun decode(bytes: ByteArray?): BlockEnds {
        if (bytes == null || bytes.isEmpty()) return BlockEnds.NONE
        val kinds = HashMap<Int, BlockEnds.Kind>(bytes.size / 2 + 1)
        var previous = -1
        var value = 0L
        var shift = 0
        for (raw in bytes) {
            val b = raw.toInt() and 0xFF
            if (shift >= 63) break
            value = value or ((b and 0x7F).toLong() shl shift)
            if ((b and 0x80) != 0) {
                shift += 7
                continue
            }
            val distance = value ushr 1
            if (distance <= 0L || distance > Int.MAX_VALUE.toLong() - (previous + 1).toLong()) break
            val index = previous + distance.toInt()
            kinds[index] = if ((value and 1L) == 0L) BlockEnds.Kind.BLOCK else BlockEnds.Kind.CELL
            previous = index
            value = 0L
            shift = 0
        }
        return BlockEnds(kinds)
    }
}
