package com.abdeen.strobe.sync

import com.abdeen.strobe.data.DocumentEntity
import com.abdeen.strobe.data.LibraryRepository
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

@Serializable
data class BackupDocumentEntry(
    val id: String,
    val title: String,
    val fileName: String,
    val author: String? = null,
    val currentWordIndex: Int,
    val furthestWordIndex: Int,
    val wordsPerMinute: Int,
    val lastReadEpochMs: Long? = null,
    val koReaderDigest: String = "",
)

@Serializable
data class StrobeBackupBundle(
    val version: Int = 1,
    val exportedAtEpochMs: Long = System.currentTimeMillis(),
    val documents: List<BackupDocumentEntry>,
)

/**
 * Local JSON metadata/progress backup & restore (pairs with KOReader Sync).
 */
object LibraryBackupManager {
    private val json = Json { prettyPrint = true; ignoreUnknownKeys = true }

    suspend fun exportJson(library: LibraryRepository): String = withContext(Dispatchers.IO) {
        val docs = library.getAllDocuments().map { d: DocumentEntity ->
            BackupDocumentEntry(
                id = d.id,
                title = d.title,
                fileName = d.fileName,
                author = d.author,
                currentWordIndex = d.currentWordIndex,
                furthestWordIndex = d.furthestWordIndex,
                wordsPerMinute = d.wordsPerMinute,
                lastReadEpochMs = d.lastReadEpochMs,
                koReaderDigest = d.koReaderDigest,
            )
        }
        json.encodeToString(StrobeBackupBundle(documents = docs))
    }

    suspend fun importProgressJson(library: LibraryRepository, rawJson: String): Int = withContext(Dispatchers.IO) {
        val bundle = json.decodeFromString<StrobeBackupBundle>(rawJson)
        var updated = 0
        for (entry in bundle.documents) {
            val existing = library.getDocument(entry.id) ?: continue
            val targetIdx = entry.currentWordIndex.coerceIn(0, (existing.wordCount - 1).coerceAtLeast(0))
            val furthest = maxOf(existing.furthestWordIndex, entry.furthestWordIndex)
                .coerceIn(0, (existing.wordCount - 1).coerceAtLeast(0))
            library.recordPosition(
                id = existing.id,
                currentIndex = targetIdx,
                furthestIndex = furthest,
                wordsPerMinute = entry.wordsPerMinute,
                touchLastRead = (entry.lastReadEpochMs ?: 0L) > (existing.lastReadEpochMs ?: 0L),
            )
            updated++
        }
        updated
    }
}
