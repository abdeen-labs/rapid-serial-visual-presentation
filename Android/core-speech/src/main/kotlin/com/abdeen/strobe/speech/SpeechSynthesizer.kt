package com.abdeen.strobe.speech

/**
 * Timed spoken output produced by either NeuTTS Mini 1 or Kokoro-82M.
 * [pcmSamples] is mono float32 audio in [-1f, 1f] at [sampleRate] Hz.
 */
data class WordTimingEvent(
    val wordIndex: Int,
    val startSeconds: Double,
    val endSeconds: Double,
)

data class SynthesizedChunk(
    val pcmSamples: FloatArray,
    val sampleRate: Int,
    val wordTimings: List<WordTimingEvent>,
    val exactTimings: Boolean,
    /** The speed [pcmSamples] runs at when played as it is. */
    val nativeWpm: Int,
)

interface SpeechSynthesizer {
    val sampleRate: Int
    /** How a displayed word is written for this voice, given the word after it. */
    fun spoken(word: String, next: String?): String = word

    /** Called with the whole document before it is read. */
    fun prepare(words: List<String>, language: String) = Unit
    fun synthesize(chunk: SpeechChunk, voice: SpeechVoice, language: String, wpm: Int): SynthesizedChunk
    fun release()
}
