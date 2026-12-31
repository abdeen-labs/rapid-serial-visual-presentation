package com.abdeen.strobe.speech

import com.k2fsa.sherpa.onnx.OfflineTts
import com.k2fsa.sherpa.onnx.OfflineTtsConfig
import com.k2fsa.sherpa.onnx.OfflineTtsKokoroModelConfig
import com.k2fsa.sherpa.onnx.OfflineTtsModelConfig
import java.io.File
import kotlin.math.abs

/**
 * On-device Kokoro-82M synthesizer powered by sherpa-onnx v2.0.4.
 * Reads through the model's word lexicon and [KokoroPronunciations], with no GPL espeak-ng.
 */
class Kokoro82mSynthesizer(
    private val modelDir: File,
    private val numThreads: Int = Runtime.getRuntime().availableProcessors().coerceIn(2, 4),
) : SpeechSynthesizer {
    override val sampleRate: Int = 24_000
    private var tts: OfflineTts? = null
    private var loadedLexicon: File? = null
    private var document: List<String> = emptyList()

    override fun spoken(word: String, next: String?): String = EnglishSpokenText.spoken(word, next)

    @Synchronized
    override fun prepare(words: List<String>, language: String) {
        if (words === document) return
        unload()
        document = words
    }

    private fun ensureLoaded(voice: SpeechVoice): OfflineTts {
        val lexicon = File(modelDir, if (voice.accent == "British") LEXICON_GB else LEXICON_US)
        tts?.let { if (loadedLexicon == lexicon) return it }
        unload()
        // sherpa-onnx ends the process over a missing file
        check(isInstalled(modelDir)) { "Kokoro-82M is not fully downloaded. Download it again in Settings." }
        val pronunciations = File(modelDir, "lexicon-document.txt")
        KokoroPronunciations.write(document, lexicon, pronunciations)

        val config = OfflineTtsConfig(
            model = OfflineTtsModelConfig(
                kokoro = OfflineTtsKokoroModelConfig(
                    model = File(modelDir, MODEL).absolutePath,
                    voices = File(modelDir, VOICES).absolutePath,
                    tokens = File(modelDir, TOKENS).absolutePath,
                    lexicon = "${lexicon.absolutePath},${pronunciations.absolutePath}",
                ),
                numThreads = numThreads,
                provider = "cpu",
            ),
            maxNumSentences = 1,
            silenceScale = 0.2f,
        )
        return OfflineTts(assetManager = null, config = config).also {
            tts = it
            loadedLexicon = lexicon
        }
    }

    @Synchronized
    override fun synthesize(chunk: SpeechChunk, voice: SpeechVoice, language: String, wpm: Int): SynthesizedChunk {
        val spans = chunk.script.wordSpans
        if (chunk.script.text.none { it.isLetter() }) return silentChunk(spans, wpm, sampleRate)
        val engine = ensureLoaded(voice)
        // Render speeds 0.85..1.30x match Strobe's Kokoro natural range; AudioTrack handles higher speeds.
        val renderSpeed = (wpm.toFloat() / NATURAL_WPM).coerceIn(0.85f, 1.30f)
        val sid = voice.kokoroSpeakerId.coerceIn(0, (engine.numSpeakers() - 1).coerceAtLeast(0))
        val audio = engine.generate(text = chunk.script.text, sid = sid, speed = renderSpeed)
        if (audio.samples.isEmpty() || audio.sampleRate <= 0) return silentChunk(spans, wpm, sampleRate)

        val first = audio.samples.indexOfFirst { abs(it) > AUDIBLE }.coerceAtLeast(0)
        val last = audio.samples.indexOfLast { abs(it) > AUDIBLE }.coerceAtLeast(first)
        val rate = audio.sampleRate.toDouble()
        return SynthesizedChunk(
            pcmSamples = audio.samples,
            sampleRate = audio.sampleRate,
            wordTimings = proportionalTimings(spans, (last - first + 1) / rate, startSeconds = first / rate),
            exactTimings = false,
            nativeWpm = (NATURAL_WPM * renderSpeed).toInt(),
        )
    }

    private fun unload() {
        tts?.free()
        tts = null
        loadedLexicon = null
    }

    @Synchronized
    override fun release() = unload()

    companion object {
        private const val MODEL = "model.int8.onnx"
        private const val VOICES = "voices.bin"
        private const val TOKENS = "tokens.txt"
        private const val LEXICON_US = "lexicon-us-en.txt"
        private const val LEXICON_GB = "lexicon-gb-en.txt"
        val MODEL_FILES = setOf(MODEL, VOICES, TOKENS, LEXICON_US, LEXICON_GB)

        /** Kokoro's overall speed at 1x, pauses included. */
        private const val NATURAL_WPM = 205f
        private const val AUDIBLE = 0.01f

        fun isInstalled(dir: File): Boolean = MODEL_FILES.all { File(dir, it).length() > 0L }
    }
}
