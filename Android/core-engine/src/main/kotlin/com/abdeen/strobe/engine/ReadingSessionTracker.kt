package com.abdeen.strobe.engine

import java.util.UUID

data class ReadingAmount(
    val words: Int = 0,
    val seconds: Double = 0.0,
) {
    val wordsPerMinute: Double?
        get() = if (seconds > 0.0) words.toDouble() / seconds * 60.0 else null

    operator fun plus(other: ReadingAmount): ReadingAmount =
        ReadingAmount(words + other.words, seconds + other.seconds)
}

data class ReadingSessionSnapshot(
    val id: String = UUID.randomUUID().toString(),
    val documentId: String?,
    val startedAtEpochMs: Long,
    val endedAtEpochMs: Long,
    val plain: ReadingAmount = ReadingAmount(),
    val voiced: ReadingAmount = ReadingAmount(),
) {
    val total: ReadingAmount get() = plain + voiced
}

/**
 * Turns a reader's play/pause lifecycle into counted reading sessions.
 * Mirrors Strobe's ReadingSessionTracker rules:
 * - >5 min pause ends the session
 * - <10 words isn't counted
 * - stretches slower than 6 s/word + 10 s cap at that rate (sleep guard)
 */
class ReadingSessionTracker(private val documentId: String?) {
    private var session: ReadingSessionSnapshot? = null
    private var stretch: Stretch? = null

    private data class Stretch(
        val startedAtEpochMs: Long,
        val playedWords: Int,
        val isVoiced: Boolean,
    )

    val isPlaying: Boolean get() = stretch != null

    fun play(atEpochMs: Long, playedWords: Int, isVoiced: Boolean): ReadingSessionSnapshot? {
        if (stretch != null) return null
        var ended: ReadingSessionSnapshot? = null
        val existing = session
        if (existing != null && (atEpochMs - existing.endedAtEpochMs) > MAXIMUM_PAUSE_MS) {
            ended = counted(existing)
            session = null
        }
        if (session == null) {
            session = ReadingSessionSnapshot(
                documentId = documentId,
                startedAtEpochMs = atEpochMs,
                endedAtEpochMs = atEpochMs,
            )
        }
        stretch = Stretch(atEpochMs, playedWords, isVoiced)
        return ended
    }

    fun pause(atEpochMs: Long, playedWords: Int) {
        val currentSession = session ?: return
        val currentStretch = stretch ?: return
        session = adding(currentStretch, currentSession, atEpochMs, playedWords)
        stretch = null
    }

    fun current(atEpochMs: Long, playedWords: Int): ReadingSessionSnapshot? {
        val base = session ?: return null
        val active = stretch
        val snap = if (active != null) adding(active, base, atEpochMs, playedWords) else base
        return counted(snap)
    }

    fun finish(atEpochMs: Long, playedWords: Int): ReadingSessionSnapshot? {
        val finished = current(atEpochMs, playedWords)
        session = null
        stretch = null
        return finished
    }

    companion object {
        const val MAXIMUM_PAUSE_SECONDS = 5.0 * 60.0
        const val MAXIMUM_PAUSE_MS = 5L * 60L * 1000L
        const val MINIMUM_WORDS = 10
        const val MAXIMUM_SECONDS_PER_WORD = 6.0
        const val STRETCH_ALLOWANCE_SECONDS = 10.0

        private fun counted(session: ReadingSessionSnapshot): ReadingSessionSnapshot? =
            if (session.total.words >= MINIMUM_WORDS) session else null

        private fun adding(
            stretch: Stretch,
            session: ReadingSessionSnapshot,
            atEpochMs: Long,
            playedWords: Int,
        ): ReadingSessionSnapshot {
            val words = (playedWords - stretch.playedWords).coerceAtLeast(0)
            val elapsedSec = ((atEpochMs - stretch.startedAtEpochMs).coerceAtLeast(0L)) / 1000.0
            val seconds = minOf(elapsedSec, words * MAXIMUM_SECONDS_PER_WORD + STRETCH_ALLOWANCE_SECONDS)
            val amount = ReadingAmount(words, seconds)
            return if (stretch.isVoiced) {
                session.copy(
                    voiced = session.voiced + amount,
                    endedAtEpochMs = maxOf(session.endedAtEpochMs, atEpochMs),
                )
            } else {
                session.copy(
                    plain = session.plain + amount,
                    endedAtEpochMs = maxOf(session.endedAtEpochMs, atEpochMs),
                )
            }
        }
    }
}
