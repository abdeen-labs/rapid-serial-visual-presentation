package com.abdeen.strobe.data

import com.abdeen.strobe.engine.BlockEndStorage
import com.abdeen.strobe.engine.BlockEnds
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest

/**
 * External binary file storage for document blobs (`filesDir/docs/<id>/`).
 * Keeps Room rows lean (avoiding Android's ~2 MB SQLite CursorWindow limit)
 * while matching Strobe iOS's newline-delimited UTF-8, raw float32 complexity,
 * and LEB128 varint block-ends formats.
 */
class DocumentBlobStore(private val baseDir: File) {
    private fun docDir(docId: String): File = File(baseDir, "docs/$docId").apply { mkdirs() }
    private fun wordsFile(docId: String): File = File(docDir(docId), "words.utf8")
    private fun complexityFile(docId: String): File = File(docDir(docId), "complexity.f32")
    private fun blockEndsFile(docId: String): File = File(docDir(docId), "block_ends.varint")
    fun coverFile(docId: String): File = File(docDir(docId), "cover.jpg")

    fun writeWords(docId: String, words: List<String>) {
        val file = wordsFile(docId)
        file.outputStream().buffered().use { out ->
            for (i in words.indices) {
                if (i > 0) out.write(0x0A)
                out.write(words[i].toByteArray(Charsets.UTF_8))
            }
        }
    }

    fun readWords(docId: String): List<String> {
        val file = wordsFile(docId)
        if (!file.exists() || file.length() == 0L) return emptyList()
        val bytes = file.readBytes()
        val words = ArrayList<String>(bytes.size / 6 + 1)
        var start = 0
        for (i in bytes.indices) {
            if (bytes[i] == 0x0A.toByte()) {
                words.add(String(bytes, start, i - start, Charsets.UTF_8))
                start = i + 1
            }
        }
        words.add(String(bytes, start, bytes.size - start, Charsets.UTF_8))
        return words
    }

    /**
     * Reads only words in [startIndex] until [endExclusive] without decoding the entire book.
     * Used by ResumePreview on the Continue Reading card and Glance widget.
     */
    fun readWordsRange(docId: String, startIndex: Int, endExclusive: Int): List<String> {
        val file = wordsFile(docId)
        val lo = startIndex.coerceAtLeast(0)
        val hi = endExclusive.coerceAtLeast(lo)
        if (!file.exists() || file.length() == 0L || lo == hi) return emptyList()

        val result = ArrayList<String>(minOf(hi - lo, 512))
        RandomAccessFile(file, "r").use { raf ->
            val buf = ByteArray(16 * 1024)
            var currentWordIdx = 0
            val wordBytes = java.io.ByteArrayOutputStream(64)
            while (currentWordIdx < hi) {
                val read = raf.read(buf)
                if (read <= 0) {
                    if (currentWordIdx >= lo && (wordBytes.size() > 0 || currentWordIdx > 0)) {
                        result.add(wordBytes.toString(Charsets.UTF_8.name()))
                    }
                    break
                }
                for (i in 0 until read) {
                    val b = buf[i]
                    if (b == 0x0A.toByte()) {
                        if (currentWordIdx >= lo) {
                            result.add(wordBytes.toString(Charsets.UTF_8.name()))
                            wordBytes.reset()
                        }
                        currentWordIdx++
                        if (currentWordIdx >= hi) break
                    } else if (currentWordIdx >= lo) {
                        wordBytes.write(b.toInt() and 0xFF)
                    }
                }
            }
        }
        return result
    }

    fun writeComplexity(docId: String, scores: FloatArray) {
        val file = complexityFile(docId)
        if (scores.isEmpty()) {
            file.delete()
            return
        }
        val bb = ByteBuffer.allocate(scores.size * 4).order(ByteOrder.LITTLE_ENDIAN)
        for (s in scores) bb.putFloat(s)
        file.writeBytes(bb.array())
    }

    fun readComplexity(docId: String): FloatArray? {
        val file = complexityFile(docId)
        if (!file.exists() || file.length() == 0L) return null
        val bytes = file.readBytes()
        val count = bytes.size / 4
        val bb = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        return FloatArray(count) { bb.getFloat() }
    }

    fun writeBlockEnds(docId: String, blockEnds: BlockEnds) {
        val file = blockEndsFile(docId)
        val encoded = BlockEndStorage.encode(blockEnds)
        if (encoded == null) {
            file.delete()
        } else {
            file.writeBytes(encoded)
        }
    }

    fun readBlockEnds(docId: String): BlockEnds {
        val file = blockEndsFile(docId)
        if (!file.exists() || file.length() == 0L) return BlockEnds.NONE
        return BlockEndStorage.decode(file.readBytes())
    }

    fun writeCover(docId: String, jpegBytes: ByteArray?): String? {
        val file = coverFile(docId)
        if (jpegBytes == null || jpegBytes.isEmpty()) {
            file.delete()
            return null
        }
        file.writeBytes(jpegBytes)
        return fingerprint(jpegBytes)
    }

    fun readCover(docId: String): ByteArray? {
        val file = coverFile(docId)
        return if (file.exists()) file.readBytes() else null
    }

    fun deleteDocument(docId: String) {
        File(baseDir, "docs/$docId").deleteRecursively()
    }

    fun wordsFingerprint(docId: String): String? {
        val file = wordsFile(docId)
        if (!file.exists()) return null
        val md = MessageDigest.getInstance("SHA-256")
        file.inputStream().buffered().use { inp ->
            val buf = ByteArray(16 * 1024)
            while (true) {
                val n = inp.read(buf)
                if (n <= 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    companion object {
        fun fingerprint(bytes: ByteArray): String {
            val md = MessageDigest.getInstance("SHA-256")
            return md.digest(bytes).joinToString("") { "%02x".format(it) }
        }
    }
}
