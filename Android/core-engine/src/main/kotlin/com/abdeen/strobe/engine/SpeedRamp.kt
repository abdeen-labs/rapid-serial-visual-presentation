package com.abdeen.strobe.engine

data class SpeedRamp(
    val isEnabled: Boolean = false,
    val startFraction: Double = 0.8,
    val durationSeconds: Double = 180.0,
) {
    fun speedFraction(afterElapsedSeconds: Double): Double {
        if (!isEnabled || durationSeconds <= 0.0 || afterElapsedSeconds >= durationSeconds) return 1.0
        val start = startFraction.coerceIn(0.1, 1.0)
        return start + (1.0 - start) * afterElapsedSeconds.coerceAtLeast(0.0) / durationSeconds
    }

    companion object {
        const val MIN_START = 0.5
        const val MAX_START = 0.95
        const val MIN_MINUTES = 1.0
        const val MAX_MINUTES = 10.0
        const val SESSION_PAUSE_SECONDS = ReadingSessionTracker.MAXIMUM_PAUSE_SECONDS
    }
}
