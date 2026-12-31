package com.abdeen.strobe.data

import com.abdeen.strobe.engine.BlockEnds
import com.abdeen.strobe.engine.Chapter
import com.abdeen.strobe.engine.ChapterHeading
import com.abdeen.strobe.engine.ReadingAmount
import com.abdeen.strobe.engine.ReadingSessionSnapshot
import com.abdeen.strobe.engine.SentenceBreak
import com.abdeen.strobe.engine.UnicodeScript
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.withContext
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.io.File
import java.security.MessageDigest

class LibraryRepository(
    private val db: StrobeDatabase,
    private val blobStore: DocumentBlobStore,
) {
    private val json = Json { ignoreUnknownKeys = true }

    val documents: Flow<List<DocumentEntity>> = db.documentDao().observeAll()

    val sessions: Flow<List<ReadingSessionSnapshot>> = db.readingSessionDao().observeAll().map { list ->
        list.map {
            ReadingSessionSnapshot(
                id = it.id,
                documentId = it.documentId,
                startedAtEpochMs = it.startedAtEpochMs,
                endedAtEpochMs = it.endedAtEpochMs,
                plain = ReadingAmount(it.plainWords, it.plainSeconds),
                voiced = ReadingAmount(it.voicedWords, it.voicedSeconds),
            )
        }
    }

    suspend fun getAllDocuments(): List<DocumentEntity> = db.documentDao().getAll()

    suspend fun getDocument(id: String): DocumentEntity? = db.documentDao().getById(id)

    fun observeDocument(id: String): Flow<DocumentEntity?> = db.documentDao().observeById(id)

    fun decodeChapters(entity: DocumentEntity): List<Chapter> =
        runCatching { json.decodeFromString<List<Chapter>>(entity.chaptersJson) }.getOrDefault(emptyList())

    fun encodeChapters(chapters: List<Chapter>): String = json.encodeToString(chapters)

    data class LoadedDocumentData(
        val words: List<String>,
        val complexityScores: FloatArray?,
        val blockEnds: BlockEnds,
        val chapters: List<Chapter>,
    )

    suspend fun loadReadingData(entity: DocumentEntity): LoadedDocumentData = withContext(Dispatchers.IO) {
        LoadedDocumentData(
            words = blobStore.readWords(entity.id),
            complexityScores = blobStore.readComplexity(entity.id),
            blockEnds = blobStore.readBlockEnds(entity.id),
            chapters = decodeChapters(entity),
        )
    }

    suspend fun insertDocument(
        id: String = java.util.UUID.randomUUID().toString(),
        title: String,
        fileName: String,
        author: String? = null,
        words: List<String>,
        complexityScores: FloatArray,
        blockEnds: BlockEnds = BlockEnds.NONE,
        chapters: List<Chapter> = emptyList(),
        coverJpeg: ByteArray? = null,
        wordsPerMinute: Int = 300,
        languageHint: String = "en",
        koReaderDigest: String? = null,
    ): DocumentEntity = withContext(Dispatchers.IO) {
        blobStore.writeWords(id, words)
        blobStore.writeComplexity(id, complexityScores)
        blobStore.writeBlockEnds(id, blockEnds)
        val coverFp = blobStore.writeCover(id, coverJpeg)
        val digest = koReaderDigest ?: md5DigestForWords(title, fileName, words)
        val entity = DocumentEntity(
            id = id,
            title = title,
            fileName = fileName,
            author = author,
            dateAddedEpochMs = System.currentTimeMillis(),
            wordsPerMinute = wordsPerMinute,
            wordCount = words.size,
            coverFingerprint = coverFp,
            koReaderDigest = digest,
            chaptersJson = encodeChapters(chapters),
            languageHint = languageHint,
        )
        db.documentDao().upsert(entity)
        entity
    }

    suspend fun recordPosition(
        id: String,
        currentIndex: Int,
        furthestIndex: Int,
        wordsPerMinute: Int,
        touchLastRead: Boolean,
    ) {
        db.documentDao().recordPosition(
            id = id,
            currentIndex = currentIndex,
            furthestCandidate = maxOf(currentIndex, furthestIndex),
            wordsPerMinute = wordsPerMinute,
            touchLastRead = touchLastRead,
            nowMs = System.currentTimeMillis(),
        )
    }

    suspend fun renameDocument(id: String, newTitle: String) {
        db.documentDao().updateTitle(id, newTitle.trim())
    }

    suspend fun updateAuthor(id: String, author: String?) {
        val cleaned = author?.trim()?.replace(Regex("""\s+"""), " ")?.takeIf { it.isNotEmpty() }
        db.documentDao().updateAuthor(id, cleaned)
    }

    suspend fun setCover(id: String, jpegBytes: ByteArray?) = withContext(Dispatchers.IO) {
        val fp = blobStore.writeCover(id, jpegBytes)
        db.documentDao().updateCoverFingerprint(id, fp)
    }

    fun coverFile(id: String): File = blobStore.coverFile(id)

    suspend fun deleteDocument(id: String) = withContext(Dispatchers.IO) {
        db.documentDao().deleteById(id)
        blobStore.deleteDocument(id)
    }

    suspend fun upsertSession(snapshot: ReadingSessionSnapshot) {
        db.readingSessionDao().upsert(
            ReadingSessionEntity(
                id = snapshot.id,
                documentId = snapshot.documentId,
                startedAtEpochMs = snapshot.startedAtEpochMs,
                endedAtEpochMs = snapshot.endedAtEpochMs,
                plainWords = snapshot.plain.words,
                plainSeconds = snapshot.plain.seconds,
                voicedWords = snapshot.voiced.words,
                voicedSeconds = snapshot.voiced.seconds,
            )
        )
    }

    suspend fun resumePreview(entity: DocumentEntity): String = withContext(Dispatchers.IO) {
        if (entity.wordCount <= 0) return@withContext ""
        val chapters = decodeChapters(entity)
        val resumeIndex = entity.currentWordIndex.coerceIn(0, entity.wordCount - 1)
        val windowStart = (resumeIndex - 200).coerceAtLeast(0)
        val windowEnd = (resumeIndex + 64).coerceAtMost(entity.wordCount)
        val slice = blobStore.readWordsRange(entity.id, windowStart, windowEnd)
        if (slice.isEmpty()) return@withContext ""
        val localIndex = (resumeIndex - windowStart).coerceIn(0, slice.lastIndex)
        val chaptersByLocal = chapters.mapNotNull { ch ->
            val local = ch.wordIndex - windowStart
            if (local in slice.indices) local to Chapter(ch.title, local) else null
        }.toMap()
        val readingStarts = ChapterHeading.readingStarts(chaptersByLocal, slice)
        val effectiveStart = readingStarts[localIndex]
            ?: SentenceBreak.sentenceStart(localIndex, slice, startsChapter = { it in chaptersByLocal })
        val nextChapter = chaptersByLocal.keys.filter { it > effectiveStart }.minOrNull() ?: slice.size
        val previewWords = slice.subList(effectiveStart, minOf(nextChapter, slice.size))
        val out = StringBuilder()
        var units = 0
        var count = 0
        for (w in previewWords) {
            if (count >= 24) break
            val wUnits = w.codePoints().map { if (UnicodeScript.isCjkCodePoint(it)) 2 else 1 }.sum()
            if (count > 0 && units + wUnits + 1 > 160) break
            if (out.isNotEmpty() && !UnicodeScript.containsCjk(w)) out.append(' ')
            out.append(w)
            units += wUnits + 1
            count++
        }
        if (effectiveStart + count < nextChapter) out.append('…')
        out.toString()
    }

    fun upNextDocument(docs: List<DocumentEntity>): DocumentEntity? {
        val unfinished = docs.filter { it.progress < 1.0 }
        return unfinished.filter { it.lastReadEpochMs != null }
            .maxByOrNull { it.lastReadEpochMs ?: 0L }
            ?: unfinished.maxByOrNull { it.dateAddedEpochMs }
    }

    fun wordsFingerprint(id: String): String? = blobStore.wordsFingerprint(id)

    companion object {
        /** Computes a deterministic MD5 document identifier for KOReader Sync. */
        fun md5DigestForWords(title: String, fileName: String, words: List<String>): String {
            val md = MessageDigest.getInstance("MD5")
            md.update(title.toByteArray(Charsets.UTF_8))
            md.update(0)
            md.update(fileName.toByteArray(Charsets.UTF_8))
            md.update(0)
            val sampleLimit = minOf(words.size, 2000)
            for (i in 0 until sampleLimit) {
                md.update(words[i].toByteArray(Charsets.UTF_8))
                md.update(0x0A)
            }
            return md.digest().joinToString("") { "%02x".format(it) }
        }
    }
}
