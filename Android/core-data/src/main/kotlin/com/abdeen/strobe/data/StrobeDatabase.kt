package com.abdeen.strobe.data

import androidx.room.Dao
import androidx.room.Database
import androidx.room.Entity
import androidx.room.Insert
import androidx.room.OnConflictStrategy
import androidx.room.PrimaryKey
import androidx.room.Query
import androidx.room.RoomDatabase
import androidx.room.Update
import kotlinx.coroutines.flow.Flow

@Entity(tableName = "documents")
data class DocumentEntity(
    @PrimaryKey val id: String,
    val title: String,
    val fileName: String,
    val author: String? = null,
    val dateAddedEpochMs: Long,
    val lastReadEpochMs: Long? = null,
    val currentWordIndex: Int = 0,
    val furthestWordIndex: Int = 0,
    val wordsPerMinute: Int = 300,
    val wordCount: Int = 0,
    val coverFingerprint: String? = null,
    /** MD5 digest matching KOReader Sync progress key (empty when unavailable). */
    val koReaderDigest: String = "",
    val chaptersJson: String = "[]",
    val languageHint: String = "en",
) {
    val displayedFurthestWordIndex: Int
        get() = maxOf(furthestWordIndex, currentWordIndex)

    val progress: Double
        get() = when {
            wordCount > 1 -> displayedFurthestWordIndex.toDouble() / (wordCount - 1).toDouble()
            wordCount == 1 -> if (lastReadEpochMs != null || displayedFurthestWordIndex > 0) 1.0 else 0.0
            else -> 0.0
        }
}

@Entity(tableName = "reading_sessions")
data class ReadingSessionEntity(
    @PrimaryKey val id: String,
    val documentId: String?,
    val startedAtEpochMs: Long,
    val endedAtEpochMs: Long,
    val plainWords: Int = 0,
    val plainSeconds: Double = 0.0,
    val voicedWords: Int = 0,
    val voicedSeconds: Double = 0.0,
)

@Dao
interface DocumentDao {
    @Query("SELECT * FROM documents ORDER BY COALESCE(lastReadEpochMs, dateAddedEpochMs) DESC")
    fun observeAll(): Flow<List<DocumentEntity>>

    @Query("SELECT * FROM documents ORDER BY COALESCE(lastReadEpochMs, dateAddedEpochMs) DESC")
    suspend fun getAll(): List<DocumentEntity>

    @Query("SELECT * FROM documents WHERE id = :id LIMIT 1")
    suspend fun getById(id: String): DocumentEntity?

    @Query("SELECT * FROM documents WHERE id = :id LIMIT 1")
    fun observeById(id: String): Flow<DocumentEntity?>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsert(document: DocumentEntity)

    @Update
    suspend fun update(document: DocumentEntity)

    @Query("DELETE FROM documents WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query(
        """
        UPDATE documents SET
            currentWordIndex = :currentIndex,
            furthestWordIndex = CASE
                WHEN :furthestCandidate > furthestWordIndex THEN :furthestCandidate
                ELSE furthestWordIndex
            END,
            wordsPerMinute = :wordsPerMinute,
            lastReadEpochMs = CASE WHEN :touchLastRead THEN :nowMs ELSE lastReadEpochMs END
        WHERE id = :id
        """
    )
    suspend fun recordPosition(
        id: String,
        currentIndex: Int,
        furthestCandidate: Int,
        wordsPerMinute: Int,
        touchLastRead: Boolean,
        nowMs: Long,
    )

    @Query("UPDATE documents SET title = :title WHERE id = :id")
    suspend fun updateTitle(id: String, title: String)

    @Query("UPDATE documents SET author = :author WHERE id = :id")
    suspend fun updateAuthor(id: String, author: String?)

    @Query("UPDATE documents SET coverFingerprint = :fingerprint WHERE id = :id")
    suspend fun updateCoverFingerprint(id: String, fingerprint: String?)
}

@Dao
interface ReadingSessionDao {
    @Query("SELECT * FROM reading_sessions ORDER BY startedAtEpochMs ASC")
    fun observeAll(): Flow<List<ReadingSessionEntity>>

    @Query("SELECT * FROM reading_sessions ORDER BY startedAtEpochMs ASC")
    suspend fun getAll(): List<ReadingSessionEntity>

    @Insert(onConflict = OnConflictStrategy.REPLACE)
    suspend fun upsert(session: ReadingSessionEntity)
}

@Database(
    entities = [DocumentEntity::class, ReadingSessionEntity::class],
    version = 1,
    exportSchema = true,
)
abstract class StrobeDatabase : RoomDatabase() {
    abstract fun documentDao(): DocumentDao
    abstract fun readingSessionDao(): ReadingSessionDao
}
